import { CountIn, LiveTake } from './LiveTake';
import { audio } from '@kit.AudioKit';
import { analyzePitchFrame } from 'libpitchanalysis.so';
import { practiceClock } from './PracticeAudio';

const WINDOW_MS = 48;
const HOP_MS = 32;
const MIN_CONFIDENCE = 0.80;
const MAX_DELIVERY_GAP_MS = 110;

export interface LivePitchFrame {
  timestampMs: number;
  deliveredAtMs: number;
  analyzedAtMs: number;
  frequencyHz: number;
  midiPitch: number;
  confidence: number;
  voiced: boolean;
}

export class LivePitchCapture {
  readonly take: LiveTake = new LiveTake();
  private capturer?: audio.AudioCapturer;
  private operations: Promise<void> = Promise.resolve();
  private generation: number = 0;
  private frameInFlight: boolean = false;
  private samples = new Int16Array(0);
  private filled: number = 0;
  private streamStartMs: number = 0;
  private receivedSamples: number = 0;
  private lastDeliveryMs: number = 0;
  private lastSentMs: number = -Infinity;
  private previousMidi: number = 0;
  private pendingOctaveMidi: number = 0;
  private frameCount: number = 0;
  private measurementStartMs: number = 0;

  start(onPitch: (frame: LivePitchFrame) => void, onInterrupted: () => void,
    cue: CountIn, onReady: (startMs: number) => void): Promise<void> {
    const generation = ++this.generation;
    const operation = this.operations.then(async () => {
      await this.releaseCapturer();
      if (generation !== this.generation) {
        return;
      }
      try {
        try {
          this.capturer = await this.open(audio.AudioSamplingRate.SAMPLE_RATE_16000);
        } catch (error) {
          if (generation !== this.generation) {
            return;
          }
          console.warn(`[LivePitch] 16 kHz format unavailable: ${(error as Error).message}`);
          this.capturer = await this.open(audio.AudioSamplingRate.SAMPLE_RATE_48000);
        }
        const capturer = this.capturer;
        if (generation !== this.generation) {
          return;
        }
        const stream = await capturer.getStreamInfo();
        const rate = stream.samplingRate;
        if ((rate !== 16000 && rate !== 48000) || stream.channels !== audio.AudioChannel.CHANNEL_1 ||
          stream.sampleFormat !== audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE) {
          throw new Error('Unsupported live PCM format');
        }
        this.samples = new Int16Array(rate * WINDOW_MS / 1000);
        this.filled = 0;
        this.receivedSamples = 0;
        this.lastDeliveryMs = 0;
        this.lastSentMs = -Infinity;
        this.frameCount = 0;
        this.resetFilter();
        let waiting = true;
        capturer.on('readData', (buffer: ArrayBuffer) => {
          if (generation === this.generation && buffer.byteLength > 0 && buffer.byteLength % 2 === 0) {
            const now = practiceClock();
            if (waiting) {
              waiting = false;
              onReady(cue.begin(now));
            }
            const pcm = cue.trim(new Int16Array(buffer), rate, now);
            if (pcm.length > 0) {
              this.receive(pcm, rate, generation, onPitch, onInterrupted);
            }
          }
        });
        capturer.on('audioInterrupt', (event: audio.InterruptEvent) => {
          if (generation === this.generation && event.forceType === audio.InterruptForceType.INTERRUPT_FORCE &&
            (event.hintType === audio.InterruptHint.INTERRUPT_HINT_PAUSE ||
              event.hintType === audio.InterruptHint.INTERRUPT_HINT_STOP)) {
            onInterrupted();
          }
        });
        await capturer.start();
        console.info(`[LivePitch] capture started PCM16 mono ${rate} Hz`);
      } catch (error) {
        await this.releaseCapturer();
        throw new Error((error as Error).message);
      }
    });
    this.operations = operation.catch(() => {});
    return operation;
  }

  stop(): Promise<void> {
    ++this.generation;
    const operation = this.operations.then(() => this.releaseCapturer());
    this.operations = operation.catch(() => {});
    return operation;
  }

  private open(rate: audio.AudioSamplingRate): Promise<audio.AudioCapturer> {
    const options: audio.AudioCapturerOptions = {
      streamInfo: {
        samplingRate: rate,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      capturerInfo: { source: audio.SourceType.SOURCE_TYPE_MIC, capturerFlags: 0 }
    };
    return audio.createAudioCapturer(options);
  }

  private async releaseCapturer(): Promise<void> {
    const capturer = this.capturer;
    this.capturer = undefined;
    if (!capturer) {
      return;
    }
    try {
      capturer.off('readData');
      capturer.off('audioInterrupt');
      if (capturer.state === audio.AudioState.STATE_RUNNING) {
        await capturer.stop();
      }
    } finally {
      await capturer.release();
      console.info('[LivePitch] capture released');
    }
  }

  private receive(data: Int16Array, rate: number, generation: number, onPitch: (frame: LivePitchFrame) => void,
    onInterrupted: () => void): void {
    this.take.append(data, rate);
    const delivered = practiceClock();
    const chunkMs = data.length * 1000 / rate;
    const estimatedDelivery = this.streamStartMs + this.receivedSamples * 1000 / rate + chunkMs;
    if (this.receivedSamples === 0 || delivered - this.lastDeliveryMs > chunkMs + MAX_DELIVERY_GAP_MS ||
      delivered - estimatedDelivery > MAX_DELIVERY_GAP_MS) {
      // Start a new segment after a delivery gap so samples are never joined across it.
      this.streamStartMs = delivered - chunkMs;
      this.receivedSamples = 0;
      this.filled = 0;
    }
    this.lastDeliveryMs = delivered;
    const hop = rate * HOP_MS / 1000;
    for (let offset = 0; offset < data.length;) {
      const count = Math.min(this.samples.length - this.filled, data.length - offset);
      this.samples.set(data.subarray(offset, offset + count), this.filled);
      this.filled += count;
      offset += count;
      if (this.filled === this.samples.length) {
        // Prefer the last complete window in a callback and keep at most one native task in flight.
        if (data.length - offset < hop && !this.frameInFlight) {
          const streamEnd = this.streamStartMs + (this.receivedSamples + offset) * 1000 / rate;
          const timestamp = Math.min(streamEnd, delivered) - WINDOW_MS / 2;
          this.process(rate, generation, timestamp, delivered, onPitch, onInterrupted);
        }
        this.samples.copyWithin(0, hop);
        this.filled -= hop;
      }
    }
    this.receivedSamples += data.length;
  }

  private resetFilter(): void {
    this.previousMidi = 0;
    this.pendingOctaveMidi = 0;
  }

  private filter(midi: number): number {
    const distance = Math.abs(midi - this.previousMidi);
    if (this.previousMidi > 0 && Math.abs(distance - 12) < 0.8 &&
      Math.abs(midi - this.pendingOctaveMidi) > 0.8) {
      this.pendingOctaveMidi = midi;
      return 0;
    }
    this.pendingOctaveMidi = 0;
    this.previousMidi = distance < 0.65 ? 0.72 * midi + 0.28 * this.previousMidi : midi;
    return this.previousMidi;
  }

  private async process(rate: number, generation: number, timestamp: number, delivered: number,
    onPitch: (frame: LivePitchFrame) => void, onInterrupted: () => void): Promise<void> {
    if (timestamp <= this.lastSentMs) {
      return;
    }
    this.frameInFlight = true;
    try {
      const estimate = await analyzePitchFrame(this.samples.buffer, rate);
      if (generation !== this.generation) {
        return;
      }
      if (timestamp - this.lastSentMs > MAX_DELIVERY_GAP_MS) {
        this.resetFilter();
      }
      this.lastSentMs = timestamp;
      if (this.frameCount === 0) {
        this.measurementStartMs = timestamp;
      } else if (this.frameCount === 30) {
        console.info(`[LivePitch] mean output spacing ${((timestamp - this.measurementStartMs) / 30).toFixed(1)} ms`);
        this.measurementStartMs = timestamp;
        this.frameCount = 0;
      }
      ++this.frameCount;
      let midi = 0;
      // Preserve genuine note changes. A near-octave jump needs a second frame
      // before acceptance, and the rejected frame remains a gap.
      if (Number.isFinite(estimate.frequencyHz) && estimate.frequencyHz >= 65 && estimate.frequencyHz <= 1050 &&
        estimate.confidence >= MIN_CONFIDENCE) {
        midi = this.filter(69 + 12 * Math.log2(estimate.frequencyHz / 440));
      } else {
        this.resetFilter();
      }
      onPitch({
        timestampMs: timestamp,
        deliveredAtMs: delivered,
        analyzedAtMs: practiceClock(),
        frequencyHz: midi > 0 ? estimate.frequencyHz : 0,
        midiPitch: midi,
        confidence: estimate.confidence,
        voiced: midi > 0
      });
    } catch (error) {
      if (generation === this.generation) {
        console.error(`[LivePitch] analysis error: ${(error as Error).message}`);
        onInterrupted();
      }
    } finally {
      this.frameInFlight = false;
    }
  }
}
