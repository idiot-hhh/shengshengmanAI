import { common } from '@kit.AbilityKit';
import { convertxml, util } from '@kit.ArkTS';
import { fileIo, picker } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { noteName } from '../model/DemoSong';
import { ImportedScore, ScoreEvent, ScoreXml, activeEvent, readScore, renderScore } from '../model/Score';
import { recognizeScore } from '../model/StaffRecognition';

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
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private player?: media.AVPlayer;
  private generation: number = 0;
  private timer: number = -1;
  private file?: fileIo.File;
  private path: string = '';

  aboutToDisappear(): void {
    this.stop();
  }

  onPageHide(): void {
    this.stop();
  }

  private host(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private async load(bundled: boolean, recognize: boolean = false): Promise<void> {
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
      const next = recognize ? await this.decodePicture(bytes) : this.decodeMusicXml(bytes);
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

  private async decodePicture(bytes: Uint8Array): Promise<ImportedScore> {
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
    this.confirmed = false;
    this.score = { title: score.title, bpm: score.bpm, duration: start, events: events };
    this.draw();
  }

  private beats(event: ScoreEvent): number {
    return Math.round((event.end - event.start) * (this.score?.bpm ?? 120) / 60 * 100) / 100;
  }

  @Builder
  reviewEvent(event: ScoreEvent, index: number) {
    Column({ space: 4 }) {
      Text('第 ' + (index + 1) + ' 段 · ' + (event.midi === null ? '休止' : noteName(event.midi)) +
        ' · ' + this.beats(event) + ' 拍').fontSize(15).fontColor('#241938')
      Row({ space: 5 }) {
        Button('降半音').fontSize(12).height(34).enabled(!this.playing && event.midi !== null && event.midi > 21)
          .onClick(() => { this.revise(index, (event.midi ?? 60) - 1, this.beats(event)); })
        Button('升半音').fontSize(12).height(34).enabled(!this.playing && event.midi !== null && event.midi < 108)
          .onClick(() => { this.revise(index, (event.midi ?? 60) + 1, this.beats(event)); })
        Button(event.midi === null ? '改为 C4' : '改为休止').fontSize(12).height(34).enabled(!this.playing)
          .onClick(() => { this.revise(index, event.midi === null ? 60 : null, this.beats(event)); })
        Button('改拍数').fontSize(12).height(34).enabled(!this.playing)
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
    const score = this.score;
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
    const score = this.score;
    if (score) {
      const index = activeEvent(score.events, milliseconds / 1000);
      if (index !== this.current) {
        this.current = index;
        this.draw();
      }
    }
  }

  private currentLabel(): string {
    const event = this.score?.events[this.current];
    return event ? '正在播放第 ' + (this.current + 1) + ' 段 · ' +
      (event.midi === null ? '休止' : noteName(event.midi)) : '按横轴查看音符和休止';
  }

  private openPractice(): void {
    const score = this.score;
    if (!score || !this.confirmed || !score.events.some((event: ScoreEvent) => event.midi !== null)) {
      this.message = '请先确认一份包含音符的曲谱。';
      return;
    }
    this.stop();
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/ResultPage',
      params: { practiceScore: score }
    }).catch(() => { this.message = '无法打开练唱页面，请重试。'; });
  }

  private draw(): void {
    const score = this.score;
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
    ctx.fillStyle = '#F5EFFB';
    ctx.fillRect(left, 8, width, height);
    ctx.font = '11px sans-serif';
    for (let i = 0; i < levels.length; i += Math.max(1, Math.ceil(levels.length / 7))) {
      const y = yFor(levels[i]);
      ctx.fillStyle = '#62596B';
      ctx.fillText(noteName(levels[i]), 0, y + 4);
      ctx.fillStyle = '#E5D9EE';
      ctx.fillRect(left, y, width, 1);
    }
    for (let i = 0; i < score.events.length; i++) {
      const event = score.events[i];
      const x = left + width * event.start / score.duration;
      const span = width * (event.end - event.start) / score.duration;
      if (i === this.current) {
        ctx.fillStyle = '#E0F2EC';
        ctx.fillRect(x, 8, span, height);
      }
      if (event.midi !== null) {
        ctx.fillStyle = i === this.current ? '#087B66' : '#8055B5';
        ctx.fillRect(x, yFor(event.midi) - 2, Math.max(1, span - 1), 4);
      }
    }
    ctx.fillStyle = '#62596B';
    ctx.fillText('0 秒', left, height + 26);
    ctx.textAlign = 'right';
    ctx.fillText(score.duration.toFixed(2) + ' 秒', left + width, height + 26);
    ctx.textAlign = 'left';
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        Button('返回练习').onClick(() => { this.getUIContext().getRouter().back(); })
        Text('导入曲谱').fontSize(28).fontWeight(FontWeight.Bold).fontColor('#241938')
        Text('选择单声部、固定速度的 MusicXML 片段。')
          .fontSize(15).fontColor('#62596B')
        Button('选择 MusicXML 文件').width('100%').height(48)
          .backgroundColor('#563384').enabled(!this.busy)
          .onClick(() => { this.load(false); })
        Button('载入四拍示例').width('100%').height(44)
          .backgroundColor('#EDE3F9').fontColor('#4D2C79').enabled(!this.busy)
          .onClick(() => { this.load(true); })
        Text('图片识谱').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#241938')
        Text('选一行清晰的印刷高音谱。支持四分音符、四分休止符和临时升号，默认 120 BPM。')
          .fontSize(14).fontColor('#62596B')
        Button('选择曲谱图片').width('100%').height(44).backgroundColor('#563384')
          .enabled(!this.busy).onClick(() => { this.load(false, true); })
        Button('识别四拍示例图片').width('100%').height(44)
          .backgroundColor('#EDE3F9').fontColor('#4D2C79').enabled(!this.busy)
          .onClick(() => { this.load(true, true); })
        if (this.score) {
          Column({ space: 10 }) {
            Text(this.score.title).fontSize(21).fontWeight(FontWeight.Bold).fontColor('#241938')
            Text(this.score.bpm + ' BPM · ' + this.score.duration.toFixed(2) + ' 秒')
              .fontSize(14).fontColor('#62596B')
            Canvas(this.canvas).width('100%').height(190)
              .onReady(() => this.draw())
              .onSizeChange(() => this.draw())
            Text(this.currentLabel()).fontSize(14).fontColor('#36554E')
            if (this.fromImage) {
              Text('校对识别结果').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#241938')
              ForEach(this.score.events, (event: ScoreEvent, index: number) => {
                this.reviewEvent(event, index)
              }, (event: ScoreEvent, index: number) => index + ':' + event.midi + ':' + event.start + ':' + event.end)
              if (!this.confirmed) {
                Button('确认识别结果').width('100%').height(44).backgroundColor('#563384')
                  .onClick(() => { this.confirmed = true; })
              }
            }
            Button(this.playing ? '停止试听' : '试听标准音').width('100%').height(48)
              .backgroundColor('#563384').enabled(!this.busy && this.confirmed)
              .onClick(() => {
                if (this.playing) {
                  this.stop();
                } else {
                  this.play();
                }
              })
            Button('用这份曲谱练唱').width('100%').height(48)
              .backgroundColor('#EDE3F9').fontColor('#4D2C79').enabled(!this.busy && this.confirmed)
              .onClick(() => this.openPractice())
          }
          .width('100%').alignItems(HorizontalAlign.Start).padding(15)
          .borderRadius(18).backgroundColor('#FFFFFF')
        }
        if (this.message) {
          Text(this.message).fontSize(14).fontColor('#8D343C')
        }
      }
      .width('100%').constraintSize({ maxWidth: 480 }).alignItems(HorizontalAlign.Start)
      .padding({ left: 22, right: 22, top: 26, bottom: 28 })
    }
    .width('100%').height('100%').align(Alignment.Top).backgroundColor('#F8F5EF')
  }
}
