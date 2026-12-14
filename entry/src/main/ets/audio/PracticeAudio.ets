import { common } from '@kit.AbilityKit';
import { systemDateTime } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';

export class RecordingQualityError extends Error {}

export interface PracticeTake {
  path: string;
  id: number;
  firstBeatSeconds?: number;
}

export const BEAT_MS = 750;
export const COUNT_IN_BEATS = 4;
export const COUNT_IN_AUDIO = 'practice-count-in.wav';
export const DEMO_AUDIO = 'practice-c-major.wav';

export function practiceClock(): number {
  return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
}

export class PracticeAudio {
  private recorder?: media.AVRecorder;
  private recordingFile?: fileIo.File;
  private player?: media.AVPlayer;
  private closePlaybackSource?: () => Promise<void>;
  private pendingPath: string = '';
  private peak: number = -1;
  private peakRead?: Promise<void>;

  latestTake(context: common.UIAbilityContext): PracticeTake | undefined {
    const directory = context.filesDir;
    let latest: PracticeTake | undefined;
    // The file name stores the recording's timing and identity together. A single
    // rename publishes a complete take, even if the app closes during cleanup.
    for (const name of fileIo.listFileSync(directory)) {
      const match = /^practice-(\d+)-(\d+)\.m4a$/.exec(name);
      if (match && (!latest || Number(match[1]) > latest.id)) {
        latest = { path: directory + '/' + name, id: Number(match[1]), firstBeatSeconds: Number(match[2]) / 1000 };
      }
    }
    const legacy = directory + '/latest-practice.m4a';
    return latest ?? (fileIo.accessSync(legacy) ? { path: legacy, id: 0 } : undefined);
  }

  async prepareRecording(context: common.UIAbilityContext): Promise<void> {
    this.pendingPath = context.filesDir + '/pending-practice.m4a';
    try {
      this.recordingFile = await fileIo.open(this.pendingPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      this.recorder = await media.createAVRecorder();
      const config: media.AVRecorderConfig = {
        audioSourceType: media.AudioSourceType.AUDIO_SOURCE_TYPE_MIC,
        profile: {
          audioBitrate: 96000,
          audioChannels: 1,
          audioCodec: media.CodecMimeType.AUDIO_AAC,
          audioSampleRate: 48000,
          fileFormat: media.ContainerFormatType.CFT_MPEG_4
        },
        url: 'fd://' + this.recordingFile.fd
      };
      await this.recorder.prepare(config);
    } catch (error) {
      await this.discardRecording();
      throw new Error((error as Error).message);
    }
  }

  async startPreparedRecording(): Promise<number> {
    if (!this.recorder) {
      throw new Error('麦克风未就绪。');
    }
    await this.recorder.start();
    const startedAt = practiceClock();
    this.peak = -1;
    this.samplePeak();
    return startedAt;
  }

  samplePeak(): void {
    const recorder = this.recorder;
    if (recorder && !this.peakRead) {
      this.peakRead = this.readPeak(recorder).then(() => {
        this.peakRead = undefined;
      });
    }
  }

  private async readPeak(recorder: media.AVRecorder): Promise<void> {
    try {
      this.peak = Math.max(this.peak, await recorder.getAudioCapturerMaxAmplitude());
    } catch (error) {
      console.warn(`Could not read microphone level: ${(error as Error).message}`);
    }
  }

  async finishRecording(context: common.UIAbilityContext, durationMs: number,
    firstBeatMs: number, previous?: PracticeTake): Promise<PracticeTake> {
    const recorder = this.recorder;
    if (!recorder) {
      throw new Error('没有进行中的录音。');
    }

    try {
      if (durationMs < 1000) {
        throw new RecordingQualityError('录音太短，请至少录 1 秒。');
      }
      await this.peakRead;
      await this.readPeak(recorder);
      await recorder.stop();
      if (this.peak === 0) {
        throw new RecordingQualityError('没有录到声音，请靠近麦克风重录。');
      }

      await this.releaseRecorder();
      const id = Math.max(Date.now(), (previous?.id ?? 0) + 1);
      const savedPath = context.filesDir + '/practice-' + id + '-' + firstBeatMs + '.m4a';
      await fileIo.rename(this.pendingPath, savedPath);
      this.pendingPath = '';
      if (previous) {
        try {
          await fileIo.unlink(previous.path);
        } catch (error) {
          console.warn(`Could not remove the prior take: ${(error as Error).message}`);
        }
      }
      return { path: savedPath, id: id, firstBeatSeconds: firstBeatMs / 1000 };
    } finally {
      await this.discardRecording();
    }
  }

  async discardRecording(): Promise<void> {
    try {
      await this.releaseRecorder();
    } finally {
      const path = this.pendingPath;
      this.pendingPath = '';
      if (path && fileIo.accessSync(path)) {
        await fileIo.unlink(path);
      }
    }
  }

  private async releaseRecorder(): Promise<void> {
    const recorder = this.recorder;
    const file = this.recordingFile;
    this.recorder = undefined;
    this.recordingFile = undefined;
    try {
      if (recorder) {
        await this.peakRead;
        await recorder.release();
      }
    } finally {
      if (file) {
        await fileIo.close(file);
      }
    }
  }

  async pickAudio(context: common.UIAbilityContext): Promise<string> {
    const selection = await new picker.AudioViewPicker(context).select({ maxSelectNumber: 1 });
    return selection[0] ?? '';
  }

  async play(path: string, onEnd: (completed: boolean) => void): Promise<void> {
    try {
      const file = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
      this.closePlaybackSource = () => fileIo.close(file);
      const length = (await fileIo.stat(file.fd)).size;
      if (length === 0) {
        throw new Error('音频文件为空。');
      }
      await this.startPlayback({ fd: file.fd, offset: 0, length: length }, onEnd);
    } catch (error) {
      await this.stopPlayback();
      throw new Error((error as Error).message);
    }
  }

  async playAsset(context: common.UIAbilityContext, name: string,
    onEnd: (completed: boolean) => void): Promise<number> {
    try {
      const resources = context.resourceManager;
      const source = await resources.getRawFd(name);
      this.closePlaybackSource = () => resources.closeRawFd(name);
      return await this.startPlayback(source, onEnd);
    } catch (error) {
      await this.stopPlayback();
      throw new Error((error as Error).message);
    }
  }

  private async startPlayback(source: media.AVFileDescriptor, onEnd: (completed: boolean) => void): Promise<number> {
    const player = await media.createAVPlayer();
    this.player = player;
    await new Promise<void>((resolve, reject) => {
      const timeout = setTimeout(() => reject(new Error('读取音频超时。')), 8000);
      player.on('error', (error) => {
        clearTimeout(timeout);
        reject(error);
        if (this.player === player) {
          onEnd(false);
        }
      });
      player.on('stateChange', (state) => {
        if (state === 'initialized') {
          clearTimeout(timeout);
          resolve();
        } else if (state === 'completed' && this.player === player) {
          onEnd(true);
        }
      });
      try {
        player.fdSrc = source;
      } catch (error) {
        clearTimeout(timeout);
        reject(error);
      }
    });

    await player.prepare();
    await player.play();
    return practiceClock();
  }

  async stopPlayback(): Promise<void> {
    const player = this.player;
    const closeSource = this.closePlaybackSource;
    this.player = undefined;
    this.closePlaybackSource = undefined;
    try {
      if (player) {
        await player.release();
      }
    } finally {
      if (closeSource) {
        await closeSource();
      }
    }
  }
}
