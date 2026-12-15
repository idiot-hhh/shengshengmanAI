import { practiceOption, ScoreHeading } from '../components/PracticeCards';
import { Palette } from '../components/PracticeNav';
import { common } from '@kit.AbilityKit';
import { convertxml, util } from '@kit.ArkTS';
import { fileIo, picker } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { textRecognition } from '@kit.CoreVisionKit';
import { readNumbers } from '../model/NumberScore';
import { noteName } from '../model/DemoSong';
import { ImportedScore, ScoreEvent, ScoreXml, activeEvent, readScore, renderScore } from '../model/Score';
import { recognizeScore } from '../model/StaffRecognition';
import { FocusDrill } from '../model/FocusDrill';
import { practiceRange, TranspositionPlan } from '../model/Transposition';

interface ScoreParams {
  lesson?: string;
  presetJson?: string;
  drillJson?: string;
  originalJson?: string;
  keyLabel?: string;
}

const MAX_FILE: number = 512 * 1024;

@Entry
@Component
struct ScorePage {
  @State score: ImportedScore | null = null;
  @State busy: boolean = false;
  @State playing: boolean = false;
  @State current: number = -1;
  @State message: string = '';
  @State fromImage: boolean = false;
  @State confirmed: boolean = false;
  @State private elapsedMs: number = 0;
  @State private original: boolean = false;
  private originalJson: string = '';
  private originalLabel: string = '';
  private scroll: Scroller = new Scroller();
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private player?: media.AVPlayer;
  private generation: number = 0;
  private timer: number = -1;
  private file?: fileIo.File;
  private path: string = '';
  @State private preset: boolean = false;
  @State private lesson: string = '';
  @State private numbers: string = '';
  @State private tempo: string = '100';
  @State private editing: boolean = false;
  @State private drill: FocusDrill | undefined = undefined;
  @State private plan: TranspositionPlan | undefined = undefined;

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as ScoreParams | undefined;
    if (params?.drillJson) {
      const drill = JSON.parse(params.drillJson) as FocusDrill;
      this.originalJson = params.originalJson ?? '';
      this.originalLabel = params.keyLabel ?? '原曲';
      this.drill = drill;
      this.score = drill.score;
    } else if (params?.presetJson) {
      this.lesson = params.lesson ?? '';
      this.score = JSON.parse(params.presetJson) as ImportedScore;
      this.plan = this.lesson ? undefined : practiceRange.prepare(this.score);
    }
    this.preset = this.score !== null;
    this.confirmed = this.preset;
  }

  aboutToDisappear(): void {
    this.stop();
  }

  onPageHide(): void {
    this.stop();
  }

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private parseNumbers(): void {
    this.stop();
    try {
      this.score = readNumbers(this.numbers, Number(this.tempo));
      this.plan = undefined;
      this.fromImage = true;
      this.confirmed = false;
      this.message = '';
      this.draw();
    } catch (error) {
      this.message = (error as Error).message;
    }
  }

  private async load(bundled: boolean, recognize: boolean = false, numbered: boolean = false): Promise<void> {
    this.stop();
    this.busy = true;
    this.message = '';
    try {
      const host = this.host();
      let bytes: Uint8Array;
      if (bundled) {
        bytes = await host.resourceManager.getRawFileContent(recognize ? 'FourBeats.png' : 'FourBeats.musicxml');
      } else {
        const options = new picker.DocumentSelectOptions();
        options.maxSelectNumber = 1;
        options.fileSuffixFilters = recognize ? ['曲谱图片|.png,.jpg,.jpeg'] : ['MusicXML|.musicxml,.xml'];
        const selected = await new picker.DocumentViewPicker(host).select(options);
        if (!selected.length) {
          return;
        }
        const file = await fileIo.open(selected[0], fileIo.OpenMode.READ_ONLY);
        try {
          const size = (await fileIo.stat(file.fd)).size;
          if (size <= 0 || size > (recognize ? 5 * 1024 * 1024 : MAX_FILE)) {
            throw new Error(recognize ? '请选择不超过 5 MB 的曲谱图片。' : '请选择不超过 512 KB 的 MusicXML 文件。');
          }
          bytes = new Uint8Array(size);
          let filled = 0;
          while (filled < size) {
            const chunk = new ArrayBuffer(Math.min(16384, size - filled));
            const count = await fileIo.read(file.fd, chunk);
            if (count <= 0) {
              throw new Error('无法完整读取曲谱。');
            }
            bytes.set(new Uint8Array(chunk, 0, count), filled);
            filled += count;
          }
        } finally {
          await fileIo.close(file);
        }
      }
      const next = recognize ? await this.decodePicture(bytes, numbered) : this.decodeMusicXml(bytes);
      this.editing = numbered;
      this.plan = recognize ? undefined : practiceRange.prepare(next);
      this.fromImage = recognize;
      this.confirmed = !recognize;
      this.score = next;
      this.draw();
    } catch (error) {
      this.message = error instanceof Error && error.message ? error.message : '无法导入这份曲谱。';
    } finally {
      this.busy = false;
    }
  }

  private decodeMusicXml(bytes: Uint8Array): ImportedScore {
    const source = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes);
    // MusicXML exports can include a standard external DOCTYPE. The score needs no DTD.
    const xml = source.replace(/<!DOCTYPE\s+score-partwise\s+(?:PUBLIC\s+["'][^"']*["']\s+|SYSTEM\s+)["'][^"']*["']\s*>/i, '');
    if (/<!DOCTYPE|<!ENTITY/i.test(xml)) {
      throw new Error('此曲谱包含不支持的 XML 声明。');
    }
    const tree = new convertxml.ConvertXML().convertToJSObject(xml) as ScoreXml;
    return readScore(tree);
  }

  private async decodePicture(bytes: Uint8Array, numbered: boolean): Promise<ImportedScore> {
    const source = image.createImageSource(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
    let pixels: image.PixelMap | undefined;
    try {
      const info = await source.getImageInfo();
      const scale = Math.min(1, 1600 / Math.max(info.size.width, info.size.height));
      pixels = await source.createPixelMap({
        desiredSize: { width: Math.max(1, Math.round(info.size.width * scale)),
          height: Math.max(1, Math.round(info.size.height * scale)) },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888
      });
      if (numbered) {
        try {
          const result = await textRecognition.recognizeText({ pixelMap: pixels });
          this.numbers = result.value.trim();
        } catch (_) {
          throw new Error('此设备未能识别简谱，请裁剪到单行数字谱或手动输入。');
        }
        this.score = null;
        this.plan = undefined;
        return readNumbers(this.numbers, Number(this.tempo));
      }
      const actual = await pixels.getImageInfo();
      const width = actual.size.width;
      const height = actual.size.height;
      const buffer = new ArrayBuffer(width * height * 4);
      await pixels.readPixels({ pixels: buffer, offset: 0, stride: width * 4,
        region: { x: 0, y: 0, size: { width: width, height: height } } });
      return recognizeScore(new Uint8Array(buffer), width, height);
    } finally {
      await pixels?.release().catch(() => {});
      await source.release().catch(() => {});
    }
  }

  private revise(index: number, midi: number | null, nextBeats: number): void {
    const score = this.score;
    if (!score || this.playing) {
      return;
    }
    let start = 0;
    const events: ScoreEvent[] = score.events.map((event: ScoreEvent, i: number): ScoreEvent => {
      const length = i === index ? nextBeats * 60 / score.bpm : event.end - event.start;
      const changed: ScoreEvent = { midi: i === index ? midi : event.midi, start: start, end: start + length };
      start = changed.end;
      return changed;
    });
    if (start > 30.00001) {
      this.message = '请将试听片段控制在 30 秒以内。';
      return;
    }
    this.message = '';
    this.plan = undefined;
    this.confirmed = false;
    this.score = { title: score.title, bpm: score.bpm, duration: start, events: events };
    this.draw();
  }

  private confirmImage(): void {
    if (this.score) {
      if (!this.score.events.some((e: ScoreEvent) => e.midi !== null)) {
        this.message = '请保留至少一个有音高的音符。';
        return;
      }
      this.message = '';
      this.scroll.scrollEdge(Edge.Top);
      this.plan = practiceRange.prepare(this.score);
      this.confirmed = true;
      this.draw();
    }
  }

  // The correction list retains original pitches. A drill already has the report's key.
  private practiceScore(): ImportedScore | null {
    return this.confirmed && !this.original && this.plan ? this.plan.score : this.score;
  }

  private beats(event: ScoreEvent): number {
    return Math.round((event.end - event.start) * (this.score?.bpm ?? 120) / 60 * 100) / 100;
  }

  @Builder
  reviewEvent(event: ScoreEvent, index: number) {
    Column({ space: 4 }) {
      Text('第 ' + (index + 1) + ' 段 · ' + (event.midi === null ? '休止' : noteName(event.midi)) +
        ' · ' + this.beats(event) + ' 拍').fontSize(15).fontColor('#122C26')
      Row({ space: 5 }) {
        Button('降半音').layoutWeight(1).padding(0).fontSize(12).height(38).backgroundColor(Palette.tint).fontColor(Palette.strong).enabled(!this.playing && event.midi !== null && event.midi > 21)
          .onClick(() => { this.revise(index, (event.midi ?? 60) - 1, this.beats(event)); })
        Button('升半音').layoutWeight(1).padding(0).fontSize(12).height(38).backgroundColor(Palette.tint).fontColor(Palette.strong).enabled(!this.playing && event.midi !== null && event.midi < 108)
          .onClick(() => { this.revise(index, (event.midi ?? 60) + 1, this.beats(event)); })
        Button(event.midi === null ? '改为 C4' : '改为休止').layoutWeight(1).padding(0).fontSize(12).height(38).backgroundColor(Palette.tint).fontColor(Palette.strong).enabled(!this.playing)
          .onClick(() => { this.revise(index, event.midi === null ? 60 : null, this.beats(event)); })
        Button('改拍数').layoutWeight(1).padding(0).fontSize(12).height(38).backgroundColor(Palette.tint).fontColor(Palette.strong).enabled(!this.playing)
          .onClick(() => { this.revise(index, event.midi, this.beats(event) >= 2 ? 0.5 : this.beats(event) * 2); })
      }
      .width('100%')
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding({ top: 4, bottom: 4 })
  }

  private stop(): void {
    this.generation++;
    if (this.timer !== -1) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    const player = this.player;
    const file = this.file;
    const path = this.path;
    this.player = undefined;
    this.file = undefined;
    this.path = '';
    this.playing = false;
    this.elapsedMs = 0;
    this.current = -1;
    this.draw();
    this.dispose(player, file, path);
  }

  private async dispose(player: media.AVPlayer | undefined, file: fileIo.File | undefined,
    path: string): Promise<void> {
    await player?.release().catch(() => {});
    if (file) {
      await fileIo.close(file).catch(() => {});
    }
    if (path) {
      await fileIo.unlink(path).catch(() => {});
    }
  }

  private fail(request: number): void {
    if (request === this.generation) {
      this.stop();
      this.message = '播放失败，请重新试听。';
    }
  }

  private async play(): Promise<void> {
    const score = this.practiceScore();
    if (!score || this.playing || !this.confirmed) {
      return;
    }
    const request = ++this.generation;
    this.playing = true;
    this.message = '';
    let pendingFile: fileIo.File | undefined;
    let pendingPath = '';
    try {
      const wav = renderScore(score);
      pendingPath = this.host().cacheDir + '/score-' + util.generateRandomUUID() + '.wav';
      pendingFile = await fileIo.open(pendingPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE);
      if (await fileIo.write(pendingFile.fd, wav) !== wav.byteLength) {
        throw new Error('写入试听音频失败。');
      }
      const player = await media.createAVPlayer();
      if (request !== this.generation) {
        await player.release();
        return;
      }
      this.player = player;
      const fd = pendingFile.fd;
      this.file = pendingFile;
      this.path = pendingPath;
      pendingFile = undefined;
      pendingPath = '';
      player.on('error', () => this.fail(request));
      player.on('stateChange', (state) => {
        if (request !== this.generation) {
          return;
        }
        if (state === 'initialized') {
          player.prepare().catch(() => this.fail(request));
        } else if (state === 'prepared') {
          player.play().catch(() => this.fail(request));
        } else if (state === 'playing') {
          this.advance(player.currentTime);
          if (this.timer === -1) {
            this.timer = setInterval(() => this.advance(player.currentTime), 30);
          }
        } else if (state === 'completed') {
          this.stop();
        }
      });
      player.fdSrc = { fd: fd, offset: 0, length: wav.byteLength };
    } catch (_) {
      this.fail(request);
    } finally {
      await this.dispose(undefined, pendingFile, pendingPath);
    }
  }

  private advance(milliseconds: number): void {
    const score = this.practiceScore();
    if (score) {
      this.elapsedMs = Math.max(0, milliseconds);
      const index = activeEvent(score.events, milliseconds / 1000);
      if (index !== this.current) {
        this.current = index;
        this.draw();
      }
    }
  }

  private currentLabel(): string {
    const event = this.practiceScore()?.events[this.current];
    if (event) {
      return '正在播放第 ' + (this.current + 1) + ' 段 · ' +
        (event.midi === null ? '休止' : noteName(event.midi));
    }
    if (this.confirmed && !this.original && this.plan && (this.plan.semitones !== 0 || this.plan.outsideNotes > 0)) {
      const shift = this.plan.semitones;
      const key = shift === 0 ? '原调' : (shift > 0 ? '升' : '降') + Math.abs(shift) + ' 个半音';
      return '练唱' + key + (this.plan.outsideNotes ? ' · 仍有 ' + this.plan.outsideNotes + ' 个音超出实测音域' : '');
    }
    return '按横轴查看音符和休止';
  }

  private openPractice(): void {
    const score = this.practiceScore();
    if (!score || !this.confirmed || !score.events.some((event: ScoreEvent) => event.midi !== null)) {
      this.message = '请先确认一份包含音符的曲谱。';
      return;
    }
    this.stop();
    if (this.drill) {
      this.getUIContext().getRouter().replaceUrl({
        url: 'pages/ResultPage', params: { drillJson: JSON.stringify(this.drill), originalJson: this.originalJson, keyLabel: this.originalLabel }
      }).catch(() => { this.message = '无法进入重练，请重试。'; });
      return;
    }
    if (this.lesson) {
      this.getUIContext().getRouter().replaceUrl({ url: 'pages/ResultPage',
        params: { practiceScore: score, lesson: this.lesson } }).catch(() => { this.message = '无法打开任务'; });
      return;
    }
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/ResultPage',
      params: { practiceScore: score, keyLabel: this.keyLabel() }
    }).catch(() => { this.message = '无法打开练唱页面，请重试。'; });
  }

  private draw(): void {
    const score = this.practiceScore();
    const ctx = this.canvas;
    if (!score || ctx.width < 60 || ctx.height < 60) {
      return;
    }
    ctx.clearRect(0, 0, ctx.width, ctx.height);
    const left = 34;
    const width = ctx.width - left - 12;
    const height = ctx.height - 34;
    const levels: number[] = [];
    for (const event of score.events) {
      if (event.midi !== null && !levels.includes(event.midi)) {
        levels.push(event.midi);
      }
    }
    levels.sort((a: number, b: number) => b - a);
    const high = levels.length ? levels[0] + 1 : 72;
    const low = levels.length ? levels[levels.length - 1] - 1 : 60;
    const yFor = (midi: number): number => 8 + (high - midi) * (height - 12) / (high - low);
    ctx.fillStyle = '#F2FAF6';
    ctx.fillRect(left, 8, width, height);
    ctx.font = '12vp sans-serif';
    for (let i = 0; i < levels.length; i += Math.max(1, Math.ceil(levels.length / 7))) {
      const y = yFor(levels[i]);
      ctx.fillStyle = '#576E64';
      ctx.fillText(noteName(levels[i]), 0, y + 4);
      ctx.fillStyle = '#D7E9E1';
      ctx.fillRect(left, y, width, 1);
    }
    let pitchedIndex = 0;
    for (let i = 0; i < score.events.length; i++) {
      const event = score.events[i];
      const x = left + width * event.start / score.duration;
      const span = width * (event.end - event.start) / score.duration;
      if (i === this.current) {
        ctx.fillStyle = '#E0F2EC';
        ctx.fillRect(x, 8, span, height);
      }
      if (event.midi !== null) {
        const focused = this.drill?.focus === pitchedIndex++;
        if (focused) {
          ctx.fillStyle = '#25E9A233';
          ctx.fillRect(x, 8, span, height);
        }
        ctx.fillStyle = i === this.current ? '#087B66' : focused ? '#B96A12' : '#3BB98B';
        ctx.fillRect(x, yFor(event.midi) - 3, Math.max(1, span - 2), 6);
      }
    }
    ctx.fillStyle = '#576E64';
    ctx.fillText('0 秒', left, height + 26);
    ctx.textAlign = 'right';
    ctx.fillText(score.duration.toFixed(2) + ' 秒', left + width, height + 26);
    ctx.textAlign = 'left';
  }

  private keyLabel(): string {
    if (this.lesson || this.drill) return this.drill ? '专项慢练' : '今日计划';
    if (!this.confirmed) return '原调校对';
    const shift = this.original ? 0 : this.plan?.semitones ?? 0;
    return shift === 0 ? '原调练唱' : '原调' + (shift > 0 ? '升高' : '降低') + Math.abs(shift) + ' 个半音';
  }

  private rangeLabel(): string {
    const range = practiceRange.measured();
    return range ? '本轮音域  ' + noteName(range.lowMidi) + ' – ' + noteName(range.highMidi) : '';
  }

  onBackPress(): boolean {
    if (this.preset || (!this.score && !this.editing)) return false;
    this.stop();
    this.message = '';
    this.original = false;
    if (this.fromImage && this.confirmed) {
      this.confirmed = false;
      this.plan = undefined;
      this.draw();
    } else if (this.score) {
      this.score = null;
      this.plan = undefined;
      this.fromImage = false;
      this.confirmed = false;
    } else {
      this.editing = false;
    }
    this.scroll.scrollEdge(Edge.Top);
    return true;
  }

  @Builder
  sources() {
    Column({ space: 12 }) {
      practiceOption($r('app.media.ui_sheet'), 'MusicXML 文件', '未压缩单声部 · 固定速度 · ≤30 秒',
        () => this.load(false))
      practiceOption($r('app.media.ui_song'), '五线谱图片', '单行印刷高音谱，支持四分音符、四分休止符与临时升号',
        () => this.load(false, true))
      practiceOption($r('app.media.ui_scale'), '数字简谱', '手动输入或识别图片，可调速度',
        () => { this.message = ''; this.editing = true; })
    }.width('100%').enabled(!this.busy)
    Column({ space: 10 }) {
      Text('试试四拍示例').fontSize(17).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
      Text('同一段旋律，体验文件导入或图片校对。').fontSize(14).fontColor(Palette.muted)
      Row({ space: 10 }) {
        Button('载入曲谱').layoutWeight(1).backgroundColor(Color.White).fontColor(Palette.strong)
          .onClick(() => this.load(true))
        Button('识别图片').layoutWeight(1).backgroundColor(Color.White).fontColor(Palette.strong)
          .onClick(() => this.load(true, true))
      }.width('100%')
    }.alignItems(HorizontalAlign.Start).padding(18).backgroundColor('#DBF3E7').borderRadius(18).enabled(!this.busy)
  }

  @Builder
  numbersEditor() {
    Text('0 休止，- 延长一拍，/ 半拍，. 附点，单引号升八度，逗号降八度。支持 1=C 等调号。')
      .fontSize(14).lineHeight(21).fontColor('#576E64')
    TextArea({ text: this.numbers, placeholder: '例  1=C  1 1 5 5 | 6 6 5 -' }).height(86)
      .backgroundColor('#FFFFFF').enabled(!this.busy && !this.playing)
      .onChange((s: string) => { this.numbers = s; this.score = null; this.message = ''; })
    Row({ space: 8 }) {
      Text('BPM')
      TextInput({ text: this.tempo }).width(90).type(InputType.Number).enabled(!this.busy && !this.playing)
        .onChange((s: string) => { this.tempo = s; this.score = null; })
      Button('解析简谱').layoutWeight(1).backgroundColor('#007A4B')
        .enabled(!this.busy && !this.playing).onClick(() => this.parseNumbers())
    }
    Button('选择印刷简谱图片').width('100%').backgroundColor('#E0F5EB').fontColor('#007A4B')
      .enabled(!this.busy).onClick(() => this.load(false, true, true))
    Text('仅识别单行印刷数字和可见符号。请校对高低音点、延音与减时线后确认。')
      .fontSize(13).fontColor('#576E64')
  }

  @Builder
  preview(score: ImportedScore) {
    ScoreHeading({ title: score.title, bpm: score.bpm, duration: score.duration, keyLabel: this.keyLabel() })
    if (this.drill) {
      Text('橙色为片段第 ' + (this.drill.focus + 1) + ' 音，先听示范，再跟唱。').fontColor(Palette.muted).fontSize(15)
    }
    Column({ space: 12 }) {
      Text('旋律走向').fontWeight(FontWeight.Bold).fontSize(17).fontColor(Palette.ink)
      Canvas(this.canvas).width('100%').height(170).onReady(() => this.draw()).onSizeChange(() => this.draw())
      Text(this.currentLabel()).fontSize(14).fontColor(Palette.strong)
      if (this.confirmed) {
        Progress({ value: this.elapsedMs, total: score.duration * 1000, type: ProgressType.Linear })
          .width('100%').color(Palette.green).backgroundColor('#DCEFE5')
        Button(this.playing ? '停止试听' : '试听标准音').width('100%').height(46)
          .backgroundColor(Palette.tint).fontColor(Palette.strong).enabled(!this.busy)
          .onClick(() => { if (this.playing) this.stop(); else this.play(); })
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(16).backgroundColor(Color.White).borderRadius(18)
    if (!this.confirmed) {
      Column({ space: 12 }) {
        Text('逐音校对').fontSize(17).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
        ForEach(score.events, (event: ScoreEvent, index: number) => {
          this.reviewEvent(event, index)
        }, (event: ScoreEvent, index: number) => index + ':' + event.midi + ':' + event.start + ':' + event.end)
      }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor(Color.White).borderRadius(18)
      Button('确认曲谱').width('100%').height(48).backgroundColor(Palette.strong)
        .onClick(() => this.confirmImage())
    } else {
      if (this.plan && this.rangeLabel()) {
        Text(this.rangeLabel()).fontSize(14).fontColor(Palette.muted)
        if (this.plan.semitones !== 0) {
          Button(this.original ? '使用推荐练唱调' : '切换到原调').width('100%')
            .backgroundColor(Color.White).fontColor(Palette.strong).enabled(!this.playing)
            .onClick(() => { this.original = !this.original; this.draw(); })
        }
      }
      Button(this.drill ? '进入专项慢练' : '开始练唱  →').width('100%').height(50)
        .backgroundColor(Palette.strong).enabled(!this.busy).onClick(() => this.openPractice())
      if (this.fromImage) {
        Button('重新校对').fontColor(Palette.strong).backgroundColor(Color.Transparent)
          .onClick(() => { this.onBackPress(); })
      }
    }
  }

  build() {
    Scroll(this.scroll) {
      Column({ space: 16 }) {
        Text('‹  返回').height(44).fontSize(16).fontColor(Palette.strong)
          .onClick(() => { if (!this.onBackPress()) this.getUIContext().getRouter().back(); })
        Text(this.score ? (this.confirmed ? '曲谱准备' : '校对曲谱') : this.editing ? '数字简谱' : '导入曲谱')
          .fontSize(26).fontWeight(FontWeight.Bold).fontColor(Palette.ink)
        if (this.score) {
          this.preview(this.score)
        } else if (this.editing) {
          this.numbersEditor()
        } else {
          this.sources()
        }
        if (this.busy) { Text('正在读取曲谱…').fontColor(Palette.muted).fontSize(14) }
        if (this.message) { Text(this.message).fontSize(14).fontColor('#8D343C') }
      }.width('100%').constraintSize({ maxWidth: 520 }).alignItems(HorizontalAlign.Start)
      .padding({ left: 16, right: 16, top: 10, bottom: 28 })
    }.width('100%').height('100%').align(Alignment.Top).backgroundColor(Palette.page).scrollBar(BarState.Off)
  }
}
