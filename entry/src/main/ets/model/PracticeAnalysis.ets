import { AnalysisResult, analyzeImportedRecording, analyzeLiveRecording, analyzeScore, decodeWav } from './AudioAnalysis';
import { ImportedScore, ScoreEvent, renderScore } from './Score';

@Concurrent
export function runPracticeAnalysis(scoreJson: string, recording: ArrayBuffer,
  lowerSecondNote: boolean): AnalysisResult {
  const score = JSON.parse(scoreJson) as ImportedScore;
  if (recording.byteLength > 0) {
    return analyzeImportedRecording(decodeWav(new Uint8Array(recording)), score);
  }
  let noteNumber = 0;
  const events = score.events.map((event: ScoreEvent): ScoreEvent => {
    const midi = event.midi;
    if (midi === null) {
      return event;
    }
    noteNumber++;
    return { start: event.start, end: event.end,
      midi: lowerSecondNote && noteNumber === 2 ? midi - 1 : midi };
  });
  const performed: ImportedScore = { title: score.title, bpm: score.bpm, duration: score.duration,
    events: events };
  return analyzeScore(decodeWav(new Uint8Array(renderScore(performed))), score);
}

@Concurrent
export function runLiveAnalysis(scoreJson: string, pcm: ArrayBuffer): AnalysisResult {
  const score = JSON.parse(scoreJson) as ImportedScore;
  return analyzeLiveRecording(new Float32Array(pcm), score);
}
