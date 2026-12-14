import { audio } from '@kit.AudioKit';
import { taskpool } from '@kit.ArkTS';
import { comparisonPcm } from '../model/Replay';
import type { ImportedScore } from '../model/Score';

@Concurrent
function mix(buffer: ArrayBuffer, wav: boolean, json: string, mode: number): ArrayBuffer {
  return comparisonPcm(buffer, wav, JSON.parse(json) as ImportedScore, mode);
}

export class ReviewPlayer {
  private device?: audio.AudioRenderer;
  private revision: number = 0;

  stop(): void {
    this.revision++;
    const device = this.device;
    this.device = undefined;
    if (device) {
      device.release().catch(() => {});
    }
  }

  async play(buffer: ArrayBuffer, wav: boolean, reference: ImportedScore,
    mode: number, ended: (failed: boolean) => void): Promise<void> {
    this.stop();
    const revision = this.revision;
    const finish = (failed: boolean): void => {
      if (revision === this.revision) {
        this.stop();
        ended(failed);
      }
    };
    try {
      const data = await taskpool.execute(new taskpool.Task(mix, buffer.slice(0), wav,
        JSON.stringify(reference), mode)) as ArrayBuffer;
      if (revision !== this.revision) return;
      const pcm = new Int16Array(data);
      const device = await audio.createAudioRenderer({
        streamInfo: { samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
          channels: audio.AudioChannel.CHANNEL_1, sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW },
        rendererInfo: { usage: audio.StreamUsage.STREAM_USAGE_MUSIC, rendererFlags: 0 }
      });
      if (revision !== this.revision) {
        await device.release();
        return;
      }
      this.device = device;
      let index = 0;
      device.on('writeData', (buffer: ArrayBuffer) => {
        const output = new Int16Array(buffer);
        output.fill(0);
        if (revision !== this.revision) return;
        output.set(pcm.subarray(index, index + output.length));
        index += output.length;
        if (index > pcm.length + 4800) finish(false);
      });
      device.on('audioInterrupt', (event: audio.InterruptEvent) => {
        if (event.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP ||
          event.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE) finish(false);
      });
      await device.start();
    } catch (_) {
      finish(true);
    }
  }
}
