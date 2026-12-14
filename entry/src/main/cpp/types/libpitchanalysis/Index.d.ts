export const analyzeAudio: (fd: number, size: number, firstBeat?: number) => Promise<string>;

export interface LivePitchEstimate {
  frequencyHz: number;
  confidence: number;
}

export const analyzePitchFrame: (pcm: ArrayBuffer, sampleRate: number) => Promise<LivePitchEstimate>;
