import { audio } from '@kit.AudioKit';
import { taskpool } from '@kit.ArkTS';
import { BackingCursor, renderBacking } from './BeatGuide';
import { ReferenceNote } from './PitchGameScore';
import { practiceClock } from './PracticeAudio';

@Concurrent
function buildBacking(notesJson: string, bpm: number, durationMs: number): ArrayBuffer {
  return renderBacking(JSON.parse(notesJson) as ReferenceNote[], bpm, durationMs);
}

function wiredOnly(devices: audio.AudioDeviceDescriptors): boolean {
  return devices.length > 0 && devices.every((device: audio.AudioDeviceDescriptor) =>
    device.deviceType === audio.DeviceType.WIRED_HEADSET ||
    device.deviceType === audio.DeviceType.WIRED_HEADPHONES ||
    device.deviceType === audio.DeviceType.USB_HEADSET);
}

// One instance per page. Serialise device operations, including late starts after a quick restart.
export class LiveBacking {
  private renderer?: audio.AudioRenderer;
  private cursor?: BackingCursor;
  private wired: boolean = false;
  private generation: number = 0;
  private pending: Promise<void> = Promise.resolve();

  start(notes: ReferenceNote[], bpm: number, durationMs: number, onMode: (label: string) => void): Promise<void> {
    const generation = ++this.generation;
    this.pending = this.pending.then(async () => {
      await this.release();
      if (generation !== this.generation) {
        return;
      }
      const task = new taskpool.Task(buildBacking, JSON.stringify(notes), bpm, durationMs);
      const data = await taskpool.execute(task) as ArrayBuffer;
      if (generation !== this.generation) {
        return;
      }
      this.cursor = new BackingCursor(new Int16Array(data), bpm);
      const options: audio.AudioRendererOptions = {
        streamInfo: {
          samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
          channels: audio.AudioChannel.CHANNEL_1,
          sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
        },
        rendererInfo: { usage: audio.StreamUsage.STREAM_USAGE_MUSIC, rendererFlags: 0 }
      };
      const renderer = await audio.createAudioRenderer(options);
      this.renderer = renderer;
      if (generation !== this.generation) {
        return;
      }
      renderer.on('writeData', (buffer: ArrayBuffer) => {
        const output = new Int16Array(buffer);
        if (generation === this.generation && this.cursor) {
          this.cursor.write(output, practiceClock(), this.wired);
        } else {
          output.fill(0);
        }
      });
      const change = (devices: audio.AudioDeviceDescriptors): void => {
        if (generation === this.generation) {
          this.wired = wiredOnly(devices);
          onMode(this.wired ? '拨弦与节拍' : '打击乐');
        }
      };
      renderer.on('outputDeviceChange', change);
      renderer.on('audioInterrupt', (event: audio.InterruptEvent) => {
        if (generation === this.generation && event.forceType === audio.InterruptForceType.INTERRUPT_FORCE &&
          (event.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE ||
          event.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP)) {
          onMode('仅视觉节拍');
          this.stop();
        }
      });
      // Warm up with silence. The first microphone buffer will arm the common clock.
      await renderer.start();
      change(renderer.getCurrentOutputDevicesSync());
    }).catch(async (error: Error) => {
      console.warn('[LiveBacking] ' + error.message);
      if (generation === this.generation) {
        onMode('仅视觉节拍');
      }
      await this.release();
    });
    return this.pending;
  }

  arm(startMs: number, positionMs: number): void {
    this.cursor?.arm(startMs, positionMs);
  }

  stop(): void {
    ++this.generation;
    this.pending = this.pending.then(() => this.release());
  }

  private async release(): Promise<void> {
    const renderer = this.renderer;
    this.renderer = undefined;
    this.cursor = undefined;
    this.wired = false;
    if (renderer) {
      try {
        renderer.off('writeData');
        renderer.off('outputDeviceChange');
        renderer.off('audioInterrupt');
      } catch (error) {
        console.warn('[LiveBacking] unsubscribe: ' + (error as Error).message);
      }
      try {
        if (renderer.state === audio.AudioState.STATE_RUNNING) {
          await renderer.stop();
        }
      } catch (error) {
        console.warn('[LiveBacking] stop: ' + (error as Error).message);
      }
      await renderer.release().catch((error: Error) => {
        console.warn('[LiveBacking] release: ' + error.message);
      });
    }
  }
}
