import { common } from '@kit.AbilityKit';
import { taskpool } from '@kit.ArkTS';
import { fileIo, picker } from '@kit.CoreFileKit';
import { DemoSong, SONGS, noteName, sampleFile } from '../model/DemoSong';
import { AnalysisResult, NoteResult, analyze, decodeWav } from '../model/AudioAnalysis';
import { ImportedScore, ScoreEvent } from '../model/Score';
import { runPracticeAnalysis } from '../model/PracticeAnalysis';
import { AnalysisChart } from './AnalysisChart';

interface ResultParams {
  songId: string;
  flatEnding: boolean;
  practiceScore?: ImportedScore;
}

@Entry
@Component
struct ResultPage {
  @State song: DemoSong = SONGS[0];
  @State result: AnalysisResult | null = null;
  @State sampleLabel: string = '';
  @State status: string = '正在分析音频…';
  @State practiceScore: ImportedScore | null = null;
  @State busy: boolean = false;
  @State message: string = '';

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as ResultParams | undefined;
    if (params?.practiceScore) {
      this.practiceScore = params.practiceScore;
      this.status = '选择一段录音开始分析';
      return;
    }
    this.song = SONGS.find((item: DemoSong) => item.id === params?.songId) ?? SONGS[0];
    const flatEnding = params?.flatEnding === true;
    this.sampleLabel = flatEnding ? '尾音偏低样本' : '标准音高样本';
    this.loadSample(flatEnding);
  }

  private async selectWav(): Promise<Uint8Array | null> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['WAV 音频|.wav'];
    const selection = await new picker.DocumentViewPicker(context).select(options);
    if (selection.length === 0) {
      return null;
    }
    const file = await fileIo.open(selection[0], fileIo.OpenMode.READ_ONLY);
    try {
      const size = (await fileIo.stat(file.fd)).size;
      if (size < 44 || size > 18 * 1024 * 1024) {
        throw new Error('请选择不超过 18 MB 的完整 WAV 文件。');
      }
      const bytes = new Uint8Array(size);
      let filled = 0;
      while (filled < size) {
        const chunk = new ArrayBuffer(Math.min(65536, size - filled));
        const count = await fileIo.read(file.fd, chunk);
        if (count <= 0) {
          throw new Error('录音文件读取不完整。');
        }
        bytes.set(new Uint8Array(chunk, 0, count), filled);
        filled += count;
      }
      return bytes;
    } finally {
      await fileIo.close(file);
    }
  }

  private async evaluate(useFile: boolean, lowerSecondNote: boolean = false): Promise<void> {
    const score = this.practiceScore;
    if (!score || this.busy) {
      return;
    }
    this.busy = true;
    this.message = '';
    try {
      const bytes = useFile ? await this.selectWav() : null;
      if (useFile && !bytes) {
        return;
      }
      this.result = null;
      this.sampleLabel = useFile ? '导入的录音' : lowerSecondNote ? '合成测试 · 第 2 个音偏低' : '合成测试 · 标准音高';
      this.status = '正在比对录音和曲谱…';
      // ArkUI observes score objects through proxies, which TaskPool cannot serialize.
      const task = new taskpool.Task(runPracticeAnalysis, JSON.stringify(score),
        bytes?.buffer ?? new ArrayBuffer(0), lowerSecondNote);
      this.result = await taskpool.execute(task) as AnalysisResult;
    } catch (error) {
      this.message = error instanceof Error && error.message ?
        error.message : '分析失败。请检查录音是否为 45 秒以内的 16 位 PCM WAV。';
      this.status = '请选择录音或重试合成测试';
    } finally {
      this.busy = false;
    }
  }

  private hasSecondNote(): boolean {
    return (this.practiceScore?.events.filter((event: ScoreEvent) => event.midi !== null).length ?? 0) >= 2;
  }

  private async loadSample(flatEnding: boolean): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const bytes = await context.resourceManager.getRawFileContent(sampleFile(this.song, flatEnding));
      this.result = analyze(decodeWav(bytes), this.song.notes);
    } catch (_) {
      this.status = '无法分析内置音频，请返回练习页重试。';
    }
  }

  private describe(note: NoteResult): string {
    if (note.cents === null) {
      return '未检测到稳定音高';
    }
    if (Math.abs(note.cents) < 3) {
      return '接近标准';
    }
    return (note.cents < 0 ? '偏低 ' : '偏高 ') + Math.abs(note.cents) + ' 音分';
  }

  private advice(result: AnalysisResult): string {
    let largest = 0;
    let index = -1;
    for (let i = 0; i < result.notes.length; i++) {
      const cents = result.notes[i].cents;
      if (cents !== null && Math.abs(cents) > largest) {
        largest = Math.abs(cents);
        index = i;
      }
    }
    if (result.coverage < 100) {
      return '有些音未检测到稳定音高。跟着节拍重练，尽量唱完整每个音。';
    }
    if (index < 0 || largest <= 50) {
      return '所有音的中位音高都在 ±50 音分范围内。';
    }
    const note = result.notes[index];
    return '第 ' + (index + 1) + ' 个音（' + noteName(note.midi) + '）' + this.describe(note) +
      '。先单独听这个音，再放慢速度跟唱。';
  }

  build() {
    Scroll() {
      Column({ space: 18 }) {
        Button('‹  返回练习')
          .height(44).fontSize(15).fontColor('#4D2C79').backgroundColor('#EDE3F9')
          .onClick(() => { this.getUIContext().getRouter().back(); })

        if (this.practiceScore) {
          Text('可以提前开始录音。请按示范速度演唱，应用会自动对齐开唱位置。')
            .fontSize(14).fontColor('#62596B')
          Button('导入练唱 WAV').width('100%').height(48)
            .backgroundColor('#563384').enabled(!this.busy)
            .onClick(() => { this.evaluate(true); })
          Row({ space: 8 }) {
            Button('测试标准音').layoutWeight(1).height(44).fontSize(13)
              .fontColor('#4D2C79').backgroundColor('#EDE3F9').enabled(!this.busy)
              .onClick(() => { this.evaluate(false); })
            Button('测试第二音偏低').layoutWeight(1).height(44).fontSize(13)
              .fontColor('#4D2C79').backgroundColor('#EDE3F9').enabled(!this.busy && this.hasSecondNote())
              .onClick(() => { this.evaluate(false, true); })
          }
          .width('100%')
          if (this.message) {
            Text(this.message).fontSize(14).fontColor('#8D343C')
          }
        }
        Column({ space: 8 }) {
          Text('练习结果').fontSize(13).fontColor('#F5D99E')
          Text(this.practiceScore?.title ?? this.song.title)
            .fontSize(26).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
          if (this.sampleLabel) {
            Text(this.sampleLabel).fontSize(15).fontColor('#E9DDFB')
          }
          if (this.result) {
            Row({ space: 5 }) {
              Text(this.result.score === null ? '—' : this.result.score.toString())
                .fontSize(60).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
              Text('/ 100').fontSize(19).fontColor('#E9DDFB').margin({ bottom: 11 })
            }
            .alignItems(VerticalAlign.Bottom)
            Text('音准分 · 有效音覆盖率 ' + this.result.coverage + '%')
              .fontSize(14).fontColor('#E9DDFB')
            if (this.result.leadingSilence > 0) {
              Text('已跳过录音开头 ' + this.result.leadingSilence.toFixed(2) + ' 秒')
                .fontSize(14).fontColor('#E9DDFB')
            }
            if (this.result.hitRate !== null) {
              Text('音高命中率 ' + this.result.hitRate + '%（±50 音分）')
                .fontSize(14).fontColor('#E9DDFB')
            }
          } else {
            Text(this.status).fontSize(15).fontColor('#E9DDFB')
          }
        }
        .width('100%').alignItems(HorizontalAlign.Start).padding(22)
        .borderRadius(22).backgroundColor('#352064')

        if (this.result) {
          AnalysisChart({ result: this.result })
          Column({ space: 11 }) {
            Text('逐音反馈').fontSize(19).fontWeight(FontWeight.Bold).fontColor('#241938')
            Text(this.advice(this.result)).fontSize(15).lineHeight(23).fontColor('#352064')
            ForEach(this.result.notes, (note: NoteResult, index: number) => {
              Row({ space: 8 }) {
                Text((index + 1) + '. ' + noteName(note.midi))
                  .fontSize(14).fontColor('#241938').layoutWeight(1)
                Text(this.describe(note))
                  .fontSize(14).fontColor(note.cents !== null && Math.abs(note.cents) > 50 ?
                    '#8D343C' : '#62596B')
              }
              .width('100%')
            }, (note: NoteResult) => note.start.toFixed(3))
          }
          .width('100%').alignItems(HorizontalAlign.Start).padding(18)
          .borderRadius(18).backgroundColor('#FFFFFF')
        }

        Button('再练一次')
          .width('100%').height(52).fontSize(16).fontWeight(FontWeight.Medium)
          .backgroundColor('#563384').fontColor('#FFFFFF')
          .onClick(() => { this.getUIContext().getRouter().back(); })
        Text(this.practiceScore ? '固定节拍 · 休止不计入音准分' : '固定节拍 · 结果由内置合成音频计算')
          .width('100%').textAlign(TextAlign.Center).fontSize(13).fontColor('#62596B')
      }
      .width('100%').constraintSize({ maxWidth: 480 }).alignItems(HorizontalAlign.Start)
      .padding({ left: 22, right: 22, top: 26, bottom: 28 })
    }
    .width('100%').height('100%').align(Alignment.Top)
    .backgroundColor('#F8F5EF').scrollBar(BarState.Off)
  }
}
