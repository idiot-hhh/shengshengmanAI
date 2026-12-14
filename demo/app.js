(() => {
  'use strict';

  const BEAT_SECONDS = 0.75;
  const BPM = 80;
  const DISCONTINUITY_SECONDS = 0.035;
  const PITCH_NAMES = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];

  const SAMPLES = [
    {
      key: 'normal',
      file: 'normal.json',
      label: '正常',
      tag: 'NORMAL',
      kind: 'pitch',
      preset: 0,
      title: '正常演奏',
      desc: '对照录音也保留实际偏差。选择一个音，比较目标和实测音高。'
    },
    {
      key: 'pitch',
      file: 'pitch.json',
      label: '音高',
      tag: 'PITCH',
      kind: 'pitch',
      preset: 2,
      title: '音高偏差',
      desc: '真实采样中的音高漂移，可观察实测曲线与参考音符的分离。'
    },
    {
      key: 'rhythm',
      file: 'rhythm.json',
      label: '节奏',
      tag: 'RHYTHM',
      kind: 'rhythm',
      preset: 5,
      title: '节奏错位',
      desc: '第 6 音起音显著滞后，参考音符与实测起音明显错位。'
    },
    {
      key: 'silent',
      file: 'silent.json',
      label: '静音',
      tag: 'SILENT',
      kind: null,
      preset: null,
      title: '静音样例',
      desc: '未检测到有效音符，用于验证空状态与请求保护。'
    }
  ];

  const els = {
    tabs: document.getElementById('sample-tabs'),
    chartTitle: document.getElementById('chart-title'),
    chartSub: document.getElementById('chart-sub'),
    statDuration: document.getElementById('stat-duration'),
    statNotes: document.getElementById('stat-notes'),
    statOnsets: document.getElementById('stat-onsets'),
    noteCount: document.getElementById('note-count'),
    chart: document.getElementById('chart'),
    chartScroll: document.getElementById('chart-scroll'),
    noteDetail: document.getElementById('note-detail'),
    coachKind: document.getElementById('coach-kind'),
    coachLead: document.getElementById('coach-lead'),
    coachBtn: document.getElementById('coach-btn'),
    coachBtnLabel: document.getElementById('coach-btn-label'),
    coachRequest: document.getElementById('coach-request'),
    coachPayload: document.getElementById('coach-payload'),
    coachStatus: document.getElementById('coach-status'),
    coachResult: document.getElementById('coach-result'),
    coachExercise: document.getElementById('coach-exercise'),
    coachMeta: document.getElementById('coach-meta'),
    noteButtons: document.getElementById('note-buttons'),
    live: document.getElementById('live-region')
  };

  const state = {
    key: null,
    sample: null,
    data: null,
    selected: null,
    loading: false,
    loadSeq: 0,
    coachSeq: 0,
    coachController: null,
    coach: {
      phase: 'disabled',
      message: '正在载入样例…',
      exercise: '',
      meta: ''
    }
  };

  let draw = null;

  const clamp = (value, min, max) => Math.min(max, Math.max(min, value));
  const isNum = (value) => typeof value === 'number' && Number.isFinite(value);
  const nf = (value) => Math.round(value * 100) / 100;

  function midiOfHz(hz) {
    if (!isNum(hz) || hz <= 0) return null;
    return 69 + 12 * Math.log2(hz / 440);
  }

  function hzOfMidi(midi) {
    return 440 * Math.pow(2, (midi - 69) / 12);
  }

  function noteName(midi) {
    const rounded = Math.round(midi);
    const index = ((rounded % 12) + 12) % 12;
    return PITCH_NAMES[index] + (Math.floor(rounded / 12) - 1);
  }

  function signed(value) {
    return value > 0 ? `+${value}` : String(value);
  }

  function formatSeconds(value) {
    return `${value.toFixed(2)} s`;
  }

  function metricsFor(note) {
    const refHz = hzOfMidi(note.midi);
    let cents = isNum(note.cents) ? note.cents : null;
    if (isNum(note.hz) && note.hz > 0) {
      cents = 1200 * Math.log2(note.hz / refHz);
    }
    const timingMs = isNum(note.actual) && isNum(note.expected)
      ? (note.actual - note.expected) * 1000
      : null;
    return { cents, timingMs, refHz };
  }

  function toneForCents(cents) {
    const abs = Math.abs(cents);
    if (abs <= 10) return 'good';
    if (abs <= 50) return 'warn';
    return 'bad';
  }

  function toneForTiming(ms) {
    const abs = Math.abs(ms);
    if (abs <= 35) return 'good';
    if (abs <= 120) return 'warn';
    return 'bad';
  }

  function centsWord(cents) {
    const abs = Math.abs(cents);
    if (abs <= 5) return '接近标准音';
    return cents > 0 ? '偏高' : '偏低';
  }

  function timingWord(ms) {
    const abs = Math.abs(ms);
    if (abs <= 20) return '基本准点';
    return ms > 0 ? '偏晚' : '偏早';
  }

  function centsPhrase(cents) {
    const rounded = Math.round(cents);
    const abs = Math.abs(rounded);
    if (abs <= 5) return `音准接近标准（${abs} 音分）`;
    return `音高${cents > 0 ? '偏高' : '偏低'} ${abs} 音分`;
  }

  function timingPhrase(ms) {
    const rounded = Math.round(ms);
    const abs = Math.abs(rounded);
    if (abs <= 20) return `起音基本准点（${abs} 毫秒）`;
    if (abs >= 1000) return `起音${rounded > 0 ? '偏晚' : '偏早'} ${(abs / 1000).toFixed(2)} 秒`;
    return `起音${rounded > 0 ? '偏晚' : '偏早'} ${abs} 毫秒`;
  }

  function centsChip(cents) {
    const rounded = Math.round(cents);
    const abs = Math.abs(rounded);
    if (abs <= 5) return '音准达标';
    return `${rounded > 0 ? '偏高' : '偏低'} ${abs}¢`;
  }

  function timingChip(ms) {
    const rounded = Math.round(ms);
    const abs = Math.abs(rounded);
    if (abs <= 20) return '起音准点';
    if (abs >= 1000) return `${rounded > 0 ? '晚' : '早'} ${(abs / 1000).toFixed(2)} s`;
    return `${rounded > 0 ? '晚' : '早'} ${abs} ms`;
  }

  function normalize(raw) {
    const points = Array.isArray(raw && raw.points)
      ? raw.points
        .filter((point) => point && isNum(point.time) && isNum(point.hz) && point.hz > 0)
        .map((point) => ({ time: point.time, hz: point.hz }))
        .sort((a, b) => a.time - b.time)
      : [];
    const onsets = Array.isArray(raw && raw.onsets)
      ? raw.onsets.filter((time) => isNum(time)).sort((a, b) => a - b)
      : [];
    const notes = Array.isArray(raw && raw.notes)
      ? raw.notes
        .filter((note) => note && isNum(note.midi))
        .map((note) => ({
          midi: Math.round(note.midi),
          expected: isNum(note.expected) ? note.expected : null,
          actual: isNum(note.actual) ? note.actual : null,
          hz: isNum(note.hz) ? note.hz : null,
          cents: isNum(note.cents) ? note.cents : null
        }))
      : [];
    return {
      duration: isNum(raw && raw.duration) ? raw.duration : 0,
      guided: Boolean(raw && raw.guided === true),
      points,
      onsets,
      notes,
      unmatchedOnsets: isNum(raw && raw.unmatchedOnsets) ? raw.unmatchedOnsets : 0
    };
  }

  function announce(message) {
    if (!els.live) return;
    els.live.textContent = message;
  }

  function setSampleTab(key) {
    els.tabs.querySelectorAll('[data-sample]').forEach((button) => {
      const active = button.dataset.sample === key;
      button.classList.toggle('is-active', active);
      button.setAttribute('aria-pressed', active ? 'true' : 'false');
    });
  }

  function canRequest() {
    return !state.loading
      && Boolean(state.data)
      && Boolean(state.sample)
      && Boolean(state.sample.kind)
      && state.selected !== null
      && Boolean(buildCoachPayload());
  }

  function buildCoachPayload() {
    if (!state.data || !state.sample || !state.sample.kind || state.selected === null) return null;
    const note = state.data.notes[state.selected];
    if (!note) return null;
    const metrics = metricsFor(note);
    let delta = null;
    if (state.sample.kind === 'pitch') {
      if (!isNum(metrics.cents)) return null;
      delta = Math.round(metrics.cents);
    } else {
      if (!isNum(metrics.timingMs)) return null;
      delta = Math.round(metrics.timingMs);
    }
    return {
      kind: state.sample.kind,
      noteIndex: state.selected + 1,
      delta,
      guided: state.data.guided === true,
      bpm: BPM
    };
  }

  function pickExercise(body) {
    if (!body) return '';
    if (typeof body.exercise === 'string' && body.exercise.trim()) return body.exercise.trim();
    if (body.exercise && typeof body.exercise === 'object') return JSON.stringify(body.exercise, null, 2);
    if (body.data && typeof body.data.exercise === 'string' && body.data.exercise.trim()) {
      return body.data.exercise.trim();
    }
    return '';
  }

  function friendlyCoachError(error) {
    const message = error && error.message ? error.message : '未知错误';
    if (message === 'HTTP 503') return '在线教练未配置。请先按本地练法跟唱。';
    if (message === 'HTTP 429') return '在线教练繁忙，请稍后重试。';
    if (message === 'HTTP 502') return '模型暂时不可用，仍可试听和慢练。';
    if (/Failed to fetch|NetworkError|Load failed|fetch failed/i.test(message)) {
      return '生成失败：无法连接 /api/coach。请确认服务端已启动，并与页面同源。';
    }
    if (/HTTP/i.test(message)) {
      return `生成失败：${message}。请确认 /api/coach 已部署。`;
    }
    if (/JSON/i.test(message)) {
      return `生成失败：${message}。请检查接口返回。`;
    }
    return `生成失败：${message}`;
  }

  function paintCoach() {
    const phase = state.coach.phase;
    const requestable = canRequest();
    els.coachBtn.disabled = phase === 'loading' || !requestable;
    els.coachBtn.classList.toggle('is-loading', phase === 'loading');
    els.coachBtnLabel.textContent = phase === 'loading'
      ? '正在生成…'
      : phase === 'success'
        ? '查看本地练法'
        : '生成 AI 练习建议';
    els.coachStatus.dataset.state = phase;
    els.coachStatus.textContent = state.coach.message;
    const local = buildCoachPayload();
    const hasResult = phase === 'success' && Boolean(state.coach.exercise);
    const showLocal = !state.loading && !hasResult && local && phase !== 'loading';
    els.coachResult.hidden = !(hasResult || showLocal);
    if (hasResult) els.coachExercise.textContent = state.coach.exercise;
    els.coachMeta.textContent = state.coach.meta || '';
    if (showLocal) {
      els.coachMeta.textContent = '本地练法';
      els.coachExercise.textContent = local.kind === 'rhythm'
        ? Math.abs(local.delta) <= 80 ? '跟着慢练音保持均匀的拍子，再回到原速。' :
          '先拍手数四拍。第 ' + local.noteIndex + ' 音' + (local.delta > 0 ? '提前准备，在拍点上唱。' : '等到拍点再唱，别抢拍。')
        : Math.abs(local.delta) <= 50 ? '跟唱相邻音，保持音高稳定。' :
          '先听差别，再用哼鸣从实测音' + (local.delta < 0 ? '向上' : '向下') + '滑到标准音，停住两拍。';
    }
  }

  function setCoachPhase(phase, message, extra) {
    state.coach = {
      phase,
      message,
      exercise: extra && extra.exercise ? extra.exercise : '',
      meta: extra && extra.meta ? extra.meta : ''
    };
    paintCoach();
  }

  function abortCoach() {
    state.coachSeq += 1;
    if (state.coachController) {
      try {
        state.coachController.abort();
      } catch (error) {
        state.coachController = null;
      }
      state.coachController = null;
    }
  }

  function defaultCoachPhase() {
    if (state.loading) return ['disabled', '正在载入样例…'];
    if (!state.data) return ['disabled', '样例尚未载入。'];
    if (!state.data.notes.length) return ['disabled', '静音样例无有效音符，已禁用 AI 建议。'];
    if (!state.sample || !state.sample.kind) return ['disabled', '当前样例不支持 AI 建议。'];
    const note = state.data.notes[state.selected];
    if (!note) return ['disabled', '当前没有可分析的音符。'];
    return ['idle', `已定位第 ${state.selected + 1} 音 ${noteName(note.midi)}，可生成针对性练习。`];
  }

  const listen = document.getElementById('listen');
  const compare = document.getElementById('compare');
  const compareInfo = document.getElementById('compare-info');
  const compareLabel = '听差别 · 先实测，再标准';
  let audio, playing = [], plan, playbackId = 0;
  function stopDrill() {
    ++playbackId;
    for (const tone of playing) tone.stop();
    playing = [];
    compare.textContent = compareLabel;
    if (plan) listen.textContent = plan.label;
  }
  function updateDrill(body = {}) {
    stopDrill();
    listen.hidden = !buildCoachPayload() || state.loading;
    compare.hidden = compareInfo.hidden = listen.hidden;
    if (listen.hidden) return;
    compareInfo.textContent = state.sample.kind === 'rhythm'
      ? '每组先响一声短拍，随后听目标音。两组分别按实测与标准起音时间合成。'
      : '根据测得的频率和目标频率合成两个音，非原始录音。';
    const ai = ['single', 'context'].includes(body.scope) && [75, 90].includes(body.percent);
    const radius = ai && body.scope === 'single' ? 0 : 1;
    const bpm = Math.round(BPM * (ai ? body.percent : 75) / 100);
    const notes = state.data.notes.slice(Math.max(0, state.selected - radius), state.selected + radius + 1);
    plan = { notes, bpm, label: (ai ? '试听 AI 练习' : '试听慢练') + ' · ' +
      notes.map(n => noteName(n.midi)).join('  ') + ' · ' + bpm + ' BPM' };
    listen.textContent = plan.label;
  }
  function contrast() {
    const note = state.data.notes[state.selected];
    const frequency = hzOfMidi(note.midi);
    if (state.sample.kind !== 'rhythm') {
      return [[0, note.hz || frequency * 2 ** (note.cents / 1200), 0.8], [1.1, frequency, 0.8]];
    }
    const delta = note.actual - note.expected;
    const pulse = Math.max(BEAT_SECONDS, -delta + 0.15);
    const first = pulse + delta;
    const second = first + 1.05;
    return [[0, 980, 0.09], [first, frequency, 0.55], [second, 980, 0.09], [second + pulse, frequency, 0.55]];
  }
  let activeButton;
  async function play(button) {
    const stopping = playing.length && activeButton === button;
    stopDrill();
    if (stopping || button.hidden) return;
    activeButton = button;
    const id = ++playbackId;
    try {
      audio ??= new AudioContext();
      await audio.resume();
      if (id !== playbackId) return;
      const start = audio.currentTime + 0.04;
      const beat = 60 / plan.bpm;
      const events = button === compare ? contrast() :
        plan.notes.map((note,i) => [i * beat, hzOfMidi(note.midi), beat]);
      for (const [offset, frequency, length] of events) {
        const t = start + offset;
        const tone = audio.createOscillator();
        const gain = audio.createGain();
        tone.frequency.value = frequency;
        gain.gain.setValueAtTime(0, t);
        gain.gain.linearRampToValueAtTime(0.16, t + 0.02);
        gain.gain.exponentialRampToValueAtTime(0.001, t + length * 0.93);
        tone.connect(gain).connect(audio.destination);
        tone.start(t);
        tone.stop(t + length);
        playing.push(tone);
      }
      button.textContent = '停止试听';
      playing.at(-1).onended = () => {
        if (id === playbackId) {
          stopDrill();
        }
      };
    } catch {
      stopDrill();
      button.textContent = '无法播放，点此重试';
    }
  }
  listen.addEventListener('click', () => play(listen));
  compare.addEventListener('click', () => play(compare));
  window.addEventListener('pagehide', stopDrill);

  function refreshCoachContext(reset) {
    if (reset) updateDrill();
    const kind = state.sample ? state.sample.kind : null;
    els.coachKind.textContent = kind ? kind.toUpperCase() : '—';
    els.coachKind.dataset.kind = kind || 'none';
    const payload = buildCoachPayload();
    if (payload && !state.loading) {
      els.coachRequest.hidden = false;
      els.coachPayload.textContent = JSON.stringify(payload);
    } else {
      els.coachRequest.hidden = true;
      els.coachPayload.textContent = '—';
    }
    if (state.loading) {
      els.coachLead.textContent = '样例载入后即可生成针对性练习。';
    } else if (!state.data) {
      els.coachLead.textContent = '样例尚未载入。';
    } else if (!state.data.notes.length) {
      els.coachLead.textContent = '该样例没有有效音符，AI 建议已关闭。';
    } else if (!kind) {
      els.coachLead.textContent = '当前样例不支持 AI 建议。';
    } else if (payload) {
      const unit = kind === 'pitch' ? '音分' : '毫秒';
      els.coachLead.textContent = `第 ${payload.noteIndex} 音 · ${kind === 'pitch' ? '音高' : '起音'}偏差 ${signed(payload.delta)} ${unit}。`;
    } else {
      els.coachLead.textContent = '当前音符缺少可用的偏差数据。';
    }
    if (reset) {
      const fallback = defaultCoachPhase();
      setCoachPhase(fallback[0], fallback[1]);
    } else {
      paintCoach();
    }
  }

  async function requestCoach() {
    if (state.coach.phase === 'success') {
      refreshCoachContext(true);
      return;
    }
    const payload = buildCoachPayload();
    if (!payload || !canRequest()) {
      const fallback = defaultCoachPhase();
      setCoachPhase(fallback[0], fallback[1]);
      return;
    }
    const requestKey = state.key;
    const requestIndex = state.selected;
    const stillSame = () => state.key === requestKey
      && state.selected === requestIndex
      && Boolean(state.data)
      && Boolean(state.sample)
      && state.sample.kind === payload.kind;
    abortCoach();
    const seq = ++state.coachSeq;
    const controller = new AbortController();
    state.coachController = controller;
    setCoachPhase('loading', '教练正在准备练习…');
    try {
      const response = await fetch('/api/coach', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Accept: 'application/json'
        },
        body: JSON.stringify(payload),
        signal: controller.signal
      });
      if (seq !== state.coachSeq || !stillSame()) return;
      let body = null;
      let badJson = false;
      try {
        body = await response.json();
      } catch (error) {
        badJson = true;
      }
      if (seq !== state.coachSeq || !stillSame()) return;
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      if (badJson) throw new Error('响应不是有效 JSON');
      if (seq !== state.coachSeq || !stillSame()) return;
      const exercise = pickExercise(body);
      if (!exercise) {
        setCoachPhase('error', '服务端未返回 exercise 字段，请检查接口返回结构。');
        return;
      }
      if (seq !== state.coachSeq || !stillSame()) return;
      const unit = payload.kind === 'pitch' ? '音分' : '毫秒';
      const cached = ['memory', 'redis'].includes(response.headers.get('X-Coach-Source'));
      setCoachPhase('success', `${cached ? '已复用 AI 建议' : '已生成 AI 建议'} · ${signed(payload.delta)} ${unit}`, {
        exercise,
        meta: `AI 练法 · 第 ${payload.noteIndex} 音`
      });
      updateDrill(body);
      announce('AI 练习建议已生成。');
    } catch (error) {
      if (error && error.name === 'AbortError') return;
      if (seq !== state.coachSeq || !stillSame()) return;
      setCoachPhase('error', friendlyCoachError(error));
    } finally {
      if (seq === state.coachSeq) state.coachController = null;
    }
  }

  async function loadSample(key, options) {
    const sample = SAMPLES.find((item) => item.key === key);
    if (!sample) return;
    const force = Boolean(options && options.force);
    if (!force && state.key === key && state.data && !state.loading) return;
    const seq = ++state.loadSeq;
    state.key = key;
    state.sample = sample;
    state.data = null;
    state.selected = null;
    state.loading = true;
    updateDrill();
    abortCoach();
    setSampleTab(key);
    state.coach = {
      phase: 'disabled',
      message: '正在载入样例…',
      exercise: '',
      meta: ''
    };
    renderLoadingState(sample);
    try {
      const response = await fetch(sample.file, {
        headers: { Accept: 'application/json' }
      });
      if (seq !== state.loadSeq) return;
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const raw = await response.json();
      if (seq !== state.loadSeq) return;
      const data = normalize(raw);
      state.data = data;
      state.loading = false;
      state.selected = data.notes.length
        ? clamp(Number.isInteger(sample.preset) ? sample.preset : 0, 0, data.notes.length - 1)
        : null;
      renderAll();
    } catch (error) {
      if (seq !== state.loadSeq) return;
      state.loading = false;
      state.data = null;
      state.selected = null;
      renderLoadError(error, sample);
    }
  }

  function renderLoadingState(sample) {
    els.chartTitle.textContent = sample.title;
    els.chartSub.textContent = '正在载入真实采样…';
    els.statDuration.textContent = '—';
    els.statNotes.textContent = '—';
    els.statOnsets.textContent = '—';
    els.noteCount.textContent = '载入中';
    els.chartScroll.scrollLeft = 0;
    els.chart.innerHTML = `<div class="chart-skeleton"><div class="chart-skeleton__bars"><span></span><span></span><span></span><span></span><span></span></div><p>正在载入 ${sample.file}…</p></div>`;
    els.noteDetail.innerHTML = '<div class="detail-skeleton"><div class="skeleton-block skeleton-block--tall"></div><div class="skeleton-block"></div><div class="skeleton-block skeleton-block--short"></div></div>';
    els.noteButtons.innerHTML = '';
    els.coachKind.textContent = '—';
    els.coachKind.dataset.kind = 'none';
    els.coachLead.textContent = '样例载入后即可生成针对性练习。';
    els.coachRequest.hidden = true;
    els.coachPayload.textContent = '—';
    draw = null;
    paintCoach();
  }

  function friendlyLoadError(error, file) {
    const message = error && error.message ? error.message : String(error);
    if (/Failed to fetch|NetworkError|Load failed|fetch failed/i.test(message)) {
      return `无法读取 ${file}。请通过本地服务器打开页面，并确认文件与本页面位于同一目录。`;
    }
    if (/HTTP/i.test(message)) return `请求 ${file} 失败（${message}）。`;
    if (/JSON|Unexpected token/i.test(message)) return `${file} 不是有效的 JSON 文件。`;
    return `读取 ${file} 失败：${message}`;
  }

  function renderLoadError(error, sample) {
    els.chartTitle.textContent = sample.title;
    els.chartSub.textContent = '数据加载失败，请检查同目录 JSON 与本地服务。';
    els.statDuration.textContent = '—';
    els.statNotes.textContent = '—';
    els.statOnsets.textContent = '—';
    els.noteCount.textContent = '—';
    els.chartScroll.scrollLeft = 0;
    els.chart.innerHTML = '<div class="chart-error"><div class="chart-error__icon">!</div><p class="chart-error__title">样例加载失败</p><p class="chart-error__text"></p><p class="chart-error__hint">请通过本地服务器打开页面；file:// 下浏览器会阻止 fetch 读取同目录 JSON。</p><button type="button" class="retry-btn">重新加载</button></div>';
    const text = els.chart.querySelector('.chart-error__text');
    if (text) text.textContent = friendlyLoadError(error, sample.file);
    const retry = els.chart.querySelector('.retry-btn');
    if (retry) retry.addEventListener('click', () => loadSample(sample.key, { force: true }));
    els.noteDetail.innerHTML = '<div class="empty-state"><p class="empty-state__title">样例未载入</p><p class="empty-state__text">无法从同目录读取分析数据，请确认页面由本地服务器提供。</p></div>';
    els.noteButtons.innerHTML = '<p class="note-buttons__empty">数据未载入，暂无可选音符。</p>';
    els.coachKind.textContent = '—';
    els.coachKind.dataset.kind = 'none';
    els.coachLead.textContent = '样例加载失败，AI 建议已禁用。';
    els.coachRequest.hidden = true;
    els.coachPayload.textContent = '—';
    draw = null;
    setCoachPhase('disabled', '样例加载失败，AI 建议已禁用。请重新加载后再试。');
  }
  function renderAll() {
    renderChartMeta();
    renderChart();
    renderNoteButtons();
    renderNoteDetail();
    refreshCoachContext(true);
  }

  function renderChartMeta() {
    const data = state.data;
    const sample = state.sample;
    if (!data || !sample) return;
    els.chartTitle.textContent = sample.title;
    els.chartSub.textContent = sample.desc;
    els.statDuration.textContent = formatSeconds(data.duration || 0);
    els.statNotes.textContent = String(data.notes.length);
    els.statOnsets.textContent = String(data.onsets.length);
    els.noteCount.textContent = data.notes.length ? `${data.notes.length} 音` : '0 音';
  }

  function computeDomains(data) {
    const notes = data.notes;
    const points = data.points;
    const lastNote = notes.length ? notes[notes.length - 1] : null;
    const lastPoint = points.length ? points[points.length - 1].time : 0;
    const lastOnset = data.onsets.length ? data.onsets[data.onsets.length - 1] : 0;
    const lastNoteEnd = notes.reduce((max, note) => {
      const start = isNum(note.expected) ? note.expected : isNum(note.actual) ? note.actual : 0;
      return Math.max(max, start + BEAT_SECONDS);
    }, 0);
    const lastNoteStart = lastNote
      ? (isNum(lastNote.expected) ? lastNote.expected : isNum(lastNote.actual) ? lastNote.actual : 0)
      : 0;
    const maxTime = Math.max(
      data.duration || 0,
      lastNoteEnd,
      lastNoteStart + BEAT_SECONDS,
      lastPoint + 0.15,
      lastOnset + 0.15,
      1
    );
    const xMax = Math.max(1, Math.ceil(maxTime - 1e-6));

    const midis = [];
    notes.forEach((note) => midis.push(note.midi));
    points.forEach((point) => {
      const midi = midiOfHz(point.hz);
      if (isNum(midi)) midis.push(midi);
    });

    let yMin = 46;
    let yMax = 61;
    if (midis.length) {
      const low = Math.min(...midis);
      const high = Math.max(...midis);
      yMin = Math.floor(low - 0.8);
      yMax = Math.ceil(high + 0.8);
    }
    if (notes.length) {
      const noteLow = Math.min(...notes.map((note) => note.midi));
      const noteHigh = Math.max(...notes.map((note) => note.midi));
      yMin = Math.min(yMin, noteLow - 1);
      yMax = Math.max(yMax, noteHigh + 1);
    }

    const rawSpan = yMax - yMin;
    const step = rawSpan <= 12 ? 2 : rawSpan <= 20 ? 3 : 4;
    yMin = Math.floor(yMin / step) * step;
    yMax = Math.ceil(yMax / step) * step;
    if (yMax - yMin < step * 2) yMax = yMin + step * 2;
    return { xMax, yMin, yMax, step };
  }

  function splitSegments(points) {
    const segments = [];
    let current = [];
    points.forEach((point) => {
      if (!isNum(point.hz) || point.hz <= 0) {
        if (current.length) segments.push(current);
        current = [];
        return;
      }
      if (current.length && point.time - current[current.length - 1].time > DISCONTINUITY_SECONDS) {
        segments.push(current);
        current = [];
      }
      current.push(point);
    });
    if (current.length) segments.push(current);
    return segments;
  }

  function gridMarkup(xMax, yMin, yMax, step, xOf, yOf, pad, W, H) {
    let markup = '';
    for (let time = 0; time <= xMax + 1e-6; time += 1) {
      const x = nf(xOf(time));
      markup += `<line class="grid-line grid-line--major" x1="${x}" y1="${pad.t}" x2="${x}" y2="${H - pad.b}"/>`;
      markup += `<text class="axis-text" x="${x}" y="${H - pad.b + 20}" text-anchor="middle">${time}s</text>`;
    }
    if (xMax <= 12) {
      for (let time = 0.5; time < xMax; time += 1) {
        const x = nf(xOf(time));
        markup += `<line class="grid-line grid-line--minor" x1="${x}" y1="${pad.t}" x2="${x}" y2="${H - pad.b}"/>`;
      }
    }
    for (let midi = yMin; midi <= yMax + 1e-6; midi += step) {
      const y = nf(yOf(midi));
      markup += `<line class="grid-line" x1="${pad.l}" y1="${y}" x2="${W - pad.r}" y2="${y}"/>`;
      markup += `<text class="axis-text axis-text--note" x="${pad.l - 14}" y="${y + 4}" text-anchor="end">${midi} · ${noteName(midi)}</text>`;
    }
    markup += `<text class="axis-title" x="${pad.l + (W - pad.l - pad.r) / 2}" y="${H - 12}" text-anchor="middle">时间 / 秒</text>`;
    const axisY = pad.t + (H - pad.t - pad.b) / 2;
    markup += `<text class="axis-title" x="18" y="${axisY}" text-anchor="middle" transform="rotate(-90 18 ${axisY})">MIDI 音高</text>`;
    return markup;
  }

  function bandMarkup(note, xOf, yOf, pad, W) {
    if (!note) return '';
    const top = yOf(note.midi + 0.5);
    const bottom = yOf(note.midi - 0.5);
    return `<g id="target-band" class="target-band" aria-hidden="true"><rect x="${pad.l}" y="${nf(top)}" width="${W - pad.l - pad.r}" height="${nf(bottom - top)}"/><text x="${pad.l + 10}" y="${nf(top + 14)}">${noteName(note.midi)} · ±50 音分容差</text></g>`;
  }

  function notesMarkup(notes, selected, xOf, yOf) {
    let markup = '';
    notes.forEach((note, index) => {
      const start = isNum(note.expected) ? note.expected : isNum(note.actual) ? note.actual : 0;
      const left = xOf(start) + 3;
      const right = xOf(start + BEAT_SECONDS) - 3;
      const width = Math.max(10, right - left);
      const top = yOf(note.midi + 0.4);
      const bottom = yOf(note.midi - 0.4);
      const height = Math.max(14, bottom - top);
      const centerY = yOf(note.midi);
      const name = noteName(note.midi);
      const active = index === selected;
      const aria = `第${index + 1}音 ${name}，参考起音 ${start.toFixed(2)} 秒`;
      markup += `<g class="ref-note${active ? ' is-selected' : ''}" data-note-index="${index}" role="button" tabindex="${active ? '0' : '-1'}" aria-pressed="${active ? 'true' : 'false'}" aria-label="${aria}" focusable="true"><rect x="${nf(left)}" y="${nf(top)}" width="${nf(width)}" height="${nf(height)}" rx="9"/><text class="ref-name" x="${nf(left + width / 2)}" y="${nf(centerY + 4.5)}" text-anchor="middle">${name}</text><text class="ref-index" x="${nf(left + 8)}" y="${nf(top + 15)}">${String(index + 1).padStart(2, '0')}</text></g>`;
    });
    return markup;
  }

  function onsetsMarkup(onsets, xOf, pad, H) {
    let markup = '';
    onsets.forEach((time) => {
      const x = nf(xOf(time));
      markup += `<line class="onset-line" x1="${x}" y1="${pad.t}" x2="${x}" y2="${H - pad.b}"/>`;
      markup += `<circle class="onset-cap" cx="${x}" cy="${H - pad.b}" r="2.8"/>`;
    });
    return markup;
  }

  function tracesMarkup(segments, xOf, yOf) {
    let markup = '';
    segments.forEach((segment) => {
      const first = segment[0];
      const firstY = yOf(midiOfHz(first.hz));
      markup += `<circle class="trace-start" cx="${nf(xOf(first.time))}" cy="${nf(firstY)}" r="2.4"/>`;
      if (segment.length > 1) {
        const path = segment.map((point, index) => {
          const command = index === 0 ? 'M' : 'L';
          return `${command}${nf(xOf(point.time))} ${nf(yOf(midiOfHz(point.hz)))}`;
        }).join(' ');
        markup += `<path class="trace" d="${path}"/>`;
      }
      const last = segment[segment.length - 1];
      markup += `<circle class="trace-end" cx="${nf(xOf(last.time))}" cy="${nf(yOf(midiOfHz(last.hz)))}" r="3.1"/>`;
    });
    return markup;
  }

  function markersMarkup(note, xOf, pad, H) {
    const expectedX = note && isNum(note.expected) ? xOf(note.expected) : 0;
    const actualX = note && isNum(note.actual) ? xOf(note.actual) : 0;
    return `<g id="active-reference" class="${note && isNum(note.expected) ? '' : 'is-hidden'}" aria-hidden="true"><line class="ref-marker" x1="${nf(expectedX)}" y1="${pad.t}" x2="${nf(expectedX)}" y2="${H - pad.b}"/></g><g id="active-onset" class="${note && isNum(note.actual) ? '' : 'is-hidden'}" aria-hidden="true"><line class="onset-active-line" x1="${nf(actualX)}" y1="${pad.t}" x2="${nf(actualX)}" y2="${H - pad.b}"/><circle class="onset-active-cap" cx="${nf(actualX)}" cy="${H - pad.b}" r="3.6"/></g>`;
  }

  function emptyMarkup(pad, plotW, plotH) {
    const cx = pad.l + plotW / 2;
    const cy = pad.t + plotH / 2 - 10;
    return `<g class="chart-empty" aria-hidden="true"><circle class="empty-ring" cx="${cx}" cy="${cy}" r="62"/><circle class="empty-core" cx="${cx}" cy="${cy}" r="44"/><line class="empty-bar" x1="${cx - 16}" y1="${cy}" x2="${cx + 16}" y2="${cy}"/><text class="empty-title" x="${cx}" y="${cy + 102}" text-anchor="middle">无有效音符</text><text class="empty-sub" x="${cx}" y="${cy + 126}" text-anchor="middle">未检测到音高曲线与实测起音</text></g>`;
  }

  function defsMarkup(pad, W) {
    return `<defs><linearGradient id="traceGrad" gradientUnits="userSpaceOnUse" x1="${pad.l}" y1="0" x2="${W - pad.r}" y2="0"><stop offset="0" stop-color="#45e0d0"/><stop offset="0.55" stop-color="#5fa8ff"/><stop offset="1" stop-color="#a78bff"/></linearGradient><linearGradient id="refActive" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#45e0d0" stop-opacity="0.28"/><stop offset="1" stop-color="#5fa8ff" stop-opacity="0.12"/></linearGradient></defs>`;
  }

  function renderChart() {
    const host = els.chart;
    const data = state.data;
    if (!data) {
      draw = null;
      return;
    }
    const domains = computeDomains(data);
    const xMax = domains.xMax;
    const yMin = domains.yMin;
    const yMax = domains.yMax;
    const step = domains.step;
    const W = 1000;
    const H = 560;
    const pad = { l: 78, r: 26, t: 34, b: 54 };
    const plotW = W - pad.l - pad.r;
    const plotH = H - pad.t - pad.b;
    const xOf = (time) => pad.l + (time / xMax) * plotW;
    const yOf = (midi) => pad.t + ((yMax - midi) / (yMax - yMin)) * plotH;
    draw = { xMax, yMin, yMax, step, W, H, pad, plotW, plotH, xOf, yOf, points: data.points };
    const note = state.selected !== null ? data.notes[state.selected] : null;
    const segments = splitSegments(data.points);
    const hasData = data.notes.length > 0 || segments.length > 0;
    const chartAria = `${state.sample.title}：时长 ${data.duration.toFixed(1)} 秒，${data.notes.length} 个参考音符，${data.onsets.length} 个实测起音。可点击参考音符查看分析。`;
    let content;
    if (hasData) {
      content = bandMarkup(note, xOf, yOf, pad, W)
        + notesMarkup(data.notes, state.selected, xOf, yOf)
        + onsetsMarkup(data.onsets, xOf, pad, H)
        + tracesMarkup(segments, xOf, yOf)
        + markersMarkup(note, xOf, pad, H)
        + `<g class="cursor" opacity="0" aria-hidden="true"><line class="cursor-line" x1="0" y1="${pad.t}" x2="0" y2="${H - pad.b}"/><circle class="cursor-dot" cx="0" cy="${pad.t}" r="4"/></g>`;
    } else {
      content = emptyMarkup(pad, plotW, plotH);
    }
    host.innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="group" aria-label="${chartAria}" preserveAspectRatio="xMidYMid meet">${defsMarkup(pad, W)}<rect class="plot-bg" x="${pad.l}" y="${pad.t}" width="${plotW}" height="${plotH}" rx="10"/>${gridMarkup(xMax, yMin, yMax, step, xOf, yOf, pad, W, H)}${content}</svg><div class="chart-tooltip" id="chart-tooltip" hidden></div>`;
    els.chartScroll.scrollLeft = 0;
    bindChart(draw);
    animateTraces(host);
    updateChartSelection();
  }

  function animateTraces(host) {
    if (window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    requestAnimationFrame(() => {
      host.querySelectorAll('.trace').forEach((path, index) => {
        let length = 0;
        try {
          length = path.getTotalLength();
        } catch (error) {
          return;
        }
        if (!length) return;
        path.style.strokeDasharray = String(length);
        path.style.strokeDashoffset = String(length);
        path.style.transition = 'none';
        void path.getBoundingClientRect();
        path.style.transition = `stroke-dashoffset 1000ms cubic-bezier(0.2, 0.7, 0.2, 1) ${Math.min(index * 90, 360)}ms`;
        path.style.strokeDashoffset = '0';
      });
    });
  }
  function bindChart(ctx) {
    const host = els.chart;
    const svg = host.querySelector('svg');
    if (!svg) {
      draw = null;
      return;
    }
    const tooltip = host.querySelector('#chart-tooltip');
    const cursor = svg.querySelector('.cursor');
    const cursorLine = cursor ? cursor.querySelector('.cursor-line') : null;
    const cursorDot = cursor ? cursor.querySelector('.cursor-dot') : null;

    const hideCursor = () => {
      if (cursor) cursor.setAttribute('opacity', '0');
      if (tooltip) tooltip.hidden = true;
    };

    const showCursor = (event) => {
      if (!ctx.points.length) {
        hideCursor();
        return;
      }
      const ctm = svg.getScreenCTM();
      if (!ctm) {
        hideCursor();
        return;
      }
      const point = svg.createSVGPoint();
      point.x = event.clientX;
      point.y = event.clientY;
      const loc = point.matrixTransform(ctm.inverse());
      if (loc.x < ctx.pad.l || loc.x > ctx.pad.l + ctx.plotW || loc.y < ctx.pad.t || loc.y > ctx.pad.t + ctx.plotH) {
        hideCursor();
        return;
      }
      const time = ((loc.x - ctx.pad.l) / ctx.plotW) * ctx.xMax;
      let nearest = null;
      let best = Infinity;
      ctx.points.forEach((samplePoint) => {
        const distance = Math.abs(samplePoint.time - time);
        if (distance < best) {
          best = distance;
          nearest = samplePoint;
        }
      });
      if (!nearest || best > 0.35) {
        hideCursor();
        return;
      }
      const midi = midiOfHz(nearest.hz);
      if (!isNum(midi)) {
        hideCursor();
        return;
      }
      const x = ctx.xOf(nearest.time);
      const y = ctx.yOf(midi);
      if (cursor) cursor.setAttribute('opacity', '1');
      if (cursorLine) {
        cursorLine.setAttribute('x1', nf(x));
        cursorLine.setAttribute('x2', nf(x));
        cursorLine.setAttribute('y1', ctx.pad.t);
        cursorLine.setAttribute('y2', ctx.H - ctx.pad.b);
      }
      if (cursorDot) {
        cursorDot.setAttribute('cx', nf(x));
        cursorDot.setAttribute('cy', nf(y));
      }
      if (tooltip) {
        tooltip.hidden = false;
        tooltip.textContent = `${nearest.time.toFixed(2)} s · ${noteName(midi)} · ${nearest.hz.toFixed(1)} Hz`;
        const box = host.getBoundingClientRect();
        const scaleX = box.width / ctx.W;
        const scaleY = box.height / ctx.H;
        const left = clamp(x * scaleX, 88, Math.max(88, box.width - 88));
        const top = y * scaleY;
        tooltip.classList.toggle('is-below', top < 58);
        tooltip.style.left = `${left}px`;
        tooltip.style.top = `${top}px`;
      }
    };

    svg.addEventListener('pointermove', showCursor, { passive: true });
    svg.addEventListener('pointerleave', hideCursor);
    svg.addEventListener('pointercancel', hideCursor);

    svg.addEventListener('click', (event) => {
      const target = event.target;
      if (!(target instanceof Element)) return;
      const group = target.closest('[data-note-index]');
      if (!group) return;
      selectNote(Number(group.dataset.noteIndex));
    });

    svg.addEventListener('keydown', (event) => {
      const target = event.target;
      const group = target instanceof Element ? target.closest('[data-note-index]') : null;
      if (group && (event.key === 'Enter' || event.key === ' ' || event.key === 'Spacebar')) {
        event.preventDefault();
        selectNote(Number(group.dataset.noteIndex), { focusChart: true });
        return;
      }
      if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') {
        const count = state.data ? state.data.notes.length : 0;
        if (!count) return;
        event.preventDefault();
        const current = state.selected === null ? 0 : state.selected;
        const next = (current + (event.key === 'ArrowRight' ? 1 : -1) + count) % count;
        selectNote(next, { focusChart: true });
      }
    });
  }

  function updateChartSelection() {
    const data = state.data;
    if (!data) return;
    els.chart.querySelectorAll('.ref-note').forEach((group) => {
      const index = Number(group.dataset.noteIndex);
      const active = index === state.selected;
      group.classList.toggle('is-selected', active);
      group.setAttribute('aria-pressed', active ? 'true' : 'false');
      group.setAttribute('tabindex', active ? '0' : '-1');
    });
    const note = state.selected !== null ? data.notes[state.selected] : null;
    if (!draw || !note) return;
    const band = els.chart.querySelector('#target-band');
    if (band) {
      const rect = band.querySelector('rect');
      const label = band.querySelector('text');
      const top = draw.yOf(note.midi + 0.5);
      const bottom = draw.yOf(note.midi - 0.5);
      if (rect) {
        rect.setAttribute('y', nf(top));
        rect.setAttribute('height', nf(bottom - top));
      }
      if (label) {
        label.setAttribute('y', nf(top + 14));
        label.textContent = `${noteName(note.midi)} · ±50 音分容差`;
      }
    }
    const referenceMarker = els.chart.querySelector('#active-reference');
    if (referenceMarker) {
      const hasExpected = isNum(note.expected);
      referenceMarker.classList.toggle('is-hidden', !hasExpected);
      if (hasExpected) {
        const line = referenceMarker.querySelector('line');
        if (line) {
          const x = nf(draw.xOf(note.expected));
          line.setAttribute('x1', x);
          line.setAttribute('x2', x);
        }
      }
    }
    const onsetMarker = els.chart.querySelector('#active-onset');
    if (onsetMarker) {
      const hasActual = isNum(note.actual);
      onsetMarker.classList.toggle('is-hidden', !hasActual);
      if (hasActual) {
        const x = nf(draw.xOf(note.actual));
        const line = onsetMarker.querySelector('line');
        const cap = onsetMarker.querySelector('circle');
        if (line) {
          line.setAttribute('x1', x);
          line.setAttribute('x2', x);
        }
        if (cap) cap.setAttribute('cx', x);
      }
    }
  }

  function describeMetrics(metrics) {
    const parts = [];
    if (isNum(metrics.cents)) parts.push(`音分 ${signed(Math.round(metrics.cents))}`);
    if (isNum(metrics.timingMs)) parts.push(`起音 ${signed(Math.round(metrics.timingMs))} 毫秒`);
    return parts.join('，') || '无可用偏差数据';
  }

  function createSpan(className, text) {
    const span = document.createElement('span');
    if (className) span.className = className;
    if (text !== undefined && text !== null) span.textContent = text;
    return span;
  }

  function renderNoteButtons() {
    const host = els.noteButtons;
    host.innerHTML = '';
    const data = state.data;
    if (!data) {
      host.innerHTML = '<p class="note-buttons__empty">数据尚未载入。</p>';
      return;
    }
    if (!data.notes.length) {
      host.innerHTML = '<p class="note-buttons__empty">该样例没有可选择的参考音符。</p>';
      return;
    }
    const fragment = document.createDocumentFragment();
    data.notes.forEach((note, index) => {
      const metrics = metricsFor(note);
      const active = index === state.selected;
      const button = document.createElement('button');
      button.type = 'button';
      button.className = `note-btn${active ? ' is-active' : ''}`;
      button.dataset.index = String(index);
      button.tabIndex = active ? 0 : -1;
      button.setAttribute('aria-pressed', active ? 'true' : 'false');
      button.setAttribute('aria-label', `第${index + 1}音 ${noteName(note.midi)}，${describeMetrics(metrics)}`);
      const top = createSpan('nb-top');
      top.append(createSpan('nb-seq', String(index + 1).padStart(2, '0')));
      top.append(createSpan('nb-midi', `MIDI ${note.midi}`));
      const name = createSpan('nb-name', noteName(note.midi));
      const badges = createSpan('nb-badges');
      if (isNum(metrics.cents)) {
        const tone = toneForCents(metrics.cents);
        badges.append(createSpan(`nb-badge tone-${tone}`, `${signed(Math.round(metrics.cents))}¢`));
      }
      if (isNum(metrics.timingMs)) {
        const tone = toneForTiming(metrics.timingMs);
        const rounded = Math.round(metrics.timingMs);
        const label = Math.abs(rounded) >= 1000
          ? `${signed(rounded)}ms`
          : `${signed(rounded)}ms`;
        badges.append(createSpan(`nb-badge tone-${tone}`, label));
      }
      button.append(top, name, badges);
      fragment.append(button);
    });
    host.append(fragment);
  }

  function updateNoteButtonsSelection() {
    els.noteButtons.querySelectorAll('.note-btn').forEach((button) => {
      const active = Number(button.dataset.index) === state.selected;
      button.classList.toggle('is-active', active);
      button.setAttribute('aria-pressed', active ? 'true' : 'false');
      button.tabIndex = active ? 0 : -1;
    });
  }

  function renderNoteDetail() {
    const host = els.noteDetail;
    if (state.loading) {
      host.innerHTML = '<div class="detail-skeleton"><div class="skeleton-block skeleton-block--tall"></div><div class="skeleton-block"></div><div class="skeleton-block skeleton-block--short"></div></div>';
      return;
    }
    const data = state.data;
    if (!data) {
      host.innerHTML = '<div class="empty-state"><p class="empty-state__title">样例未载入</p><p class="empty-state__text">请检查数据文件或重新加载。</p></div>';
      return;
    }
    if (!data.notes.length) {
      host.innerHTML = '<div class="empty-state"><span class="empty-state__glyph">∅</span><p class="empty-state__title">无有效音符</p><p class="empty-state__text">静音样例未检测到音高曲线与实测起音，无法计算音分或起音偏差。</p><p class="empty-state__hint">AI 练习建议已禁用。</p></div>';
      return;
    }
    const index = state.selected !== null ? state.selected : 0;
    const note = data.notes[index];
    if (!note) {
      host.innerHTML = '<div class="empty-state"><p class="empty-state__title">暂无可分析音符</p></div>';
      return;
    }
    const name = noteName(note.midi);
    const metrics = metricsFor(note);
    const kind = state.sample && state.sample.kind ? state.sample.kind : 'pitch';
    const centsTone = isNum(metrics.cents) ? toneForCents(metrics.cents) : 'warn';
    const timingTone = isNum(metrics.timingMs) ? toneForTiming(metrics.timingMs) : 'warn';
    const primaryTone = kind === 'rhythm' ? timingTone : centsTone;
    const centsDomain = isNum(metrics.cents) ? Math.max(100, Math.ceil(Math.abs(metrics.cents) / 50) * 50) : 100;
    const timingDomain = isNum(metrics.timingMs) ? Math.max(200, Math.ceil(Math.abs(metrics.timingMs) / 100) * 100) : 200;
    const centsPos = isNum(metrics.cents) ? clamp(((metrics.cents + centsDomain) / (2 * centsDomain)) * 100, 0, 100) : 50;
    const timingPos = isNum(metrics.timingMs) ? clamp(((metrics.timingMs + timingDomain) / (2 * timingDomain)) * 100, 0, 100) : 50;
    const chipText = kind === 'rhythm'
      ? (isNum(metrics.timingMs) ? timingChip(metrics.timingMs) : '无起音数据')
      : (isNum(metrics.cents) ? centsChip(metrics.cents) : '无音高数据');
    const summary = [];
    if (isNum(metrics.cents)) summary.push(centsPhrase(metrics.cents));
    if (isNum(metrics.timingMs)) summary.push(timingPhrase(metrics.timingMs));
    const summaryText = summary.length ? `${summary.join('；')}。` : '当前音符缺少可用的偏差数据。';
    const centsMeter = isNum(metrics.cents)
      ? `<div class="meter" role="img" aria-label="音分偏差 ${signed(Math.round(metrics.cents))}，范围正负 ${centsDomain}"><span class="meter-bar"></span><span class="meter-zero"></span><span class="meter-pin" style="left:${centsPos.toFixed(1)}%;--tone:var(--${centsTone})"></span></div><div class="meter-labels"><span>偏低 ${centsDomain}</span><span>0</span><span>偏高 +${centsDomain}</span></div>`
      : '';
    const timingMeter = isNum(metrics.timingMs)
      ? `<div class="meter" role="img" aria-label="起音偏差 ${signed(Math.round(metrics.timingMs))} 毫秒，范围正负 ${timingDomain} 毫秒"><span class="meter-bar"></span><span class="meter-zero"></span><span class="meter-pin" style="left:${timingPos.toFixed(1)}%;--tone:var(--${timingTone})"></span></div><div class="meter-labels"><span>偏早 ${timingDomain}</span><span>准</span><span>偏晚 +${timingDomain}</span></div>`
      : '';
    const centsSub = isNum(metrics.cents)
      ? `${centsWord(metrics.cents)} · 目标 ${metrics.refHz.toFixed(1)} Hz${isNum(note.hz) ? `，实测 ${note.hz.toFixed(1)} Hz` : ''}。`
      : '缺少实测频率，无法换算音分。';
    const timingSub = isNum(metrics.timingMs) && isNum(note.expected) && isNum(note.actual)
      ? `参考 ${note.expected.toFixed(2)} s → 实测 ${note.actual.toFixed(2)} s，${timingWord(metrics.timingMs)}。`
      : '缺少参考或实测起音时间。';
    host.innerHTML = `<div class="note-head"><div><p class="note-kicker">第 ${index + 1} 音 · 共 ${data.notes.length} 音</p><div class="note-title"><span class="note-name">${name}</span><span class="note-midi">MIDI ${note.midi}</span></div></div><span class="tone-chip tone-${primaryTone}">${chipText}</span></div><p class="note-summary">${summaryText}</p><div class="metric${kind === 'pitch' ? ' is-primary' : ''}"><div class="metric-head"><span class="metric-title">音分偏差${kind === 'pitch' ? ' · 主指标' : ''}</span><span class="metric-value tone-${centsTone}">${isNum(metrics.cents) ? signed(Math.round(metrics.cents)) : '—'}<small>音分</small></span></div>${centsMeter}<p class="metric-sub">${centsSub}</p></div><div class="metric${kind === 'rhythm' ? ' is-primary' : ''}"><div class="metric-head"><span class="metric-title">起音偏差${kind === 'rhythm' ? ' · 主指标' : ''}</span><span class="metric-value tone-${timingTone}">${isNum(metrics.timingMs) ? signed(Math.round(metrics.timingMs)) : '—'}<small>毫秒</small></span></div>${timingMeter}<p class="metric-sub">${timingSub}</p></div>`;
  }

  function focusNoteButton(index) {
    const button = els.noteButtons.querySelector(`.note-btn[data-index="${index}"]`);
    if (button) button.focus({ preventScroll: true });
  }

  function focusChartNote(index) {
    const group = els.chart.querySelector(`.ref-note[data-note-index="${index}"]`);
    if (group) group.focus({ preventScroll: true });
  }

  function selectNote(index, options) {
    const opts = options || {};
    const data = state.data;
    if (!data) return;
    const next = Number(index);
    if (!Number.isInteger(next) || !data.notes[next]) return;
    if (next === state.selected) {
      if (opts.focusButton) focusNoteButton(next);
      if (opts.focusChart) focusChartNote(next);
      return;
    }
    state.selected = next;
    abortCoach();
    updateChartSelection();
    updateNoteButtonsSelection();
    renderNoteDetail();
    refreshCoachContext(true);
    if (opts.focusButton) focusNoteButton(next);
    if (opts.focusChart) focusChartNote(next);
    announce(`已选择第 ${next + 1} 音 ${noteName(data.notes[next].midi)}`);
  }

  els.tabs.addEventListener('click', (event) => {
    const target = event.target;
    if (!(target instanceof Element)) return;
    const button = target.closest('[data-sample]');
    if (!button) return;
    loadSample(button.dataset.sample);
  });

  els.coachBtn.addEventListener('click', requestCoach);

  els.noteButtons.addEventListener('click', (event) => {
    const target = event.target;
    if (!(target instanceof Element)) return;
    const button = target.closest('.note-btn');
    if (!button) return;
    selectNote(Number(button.dataset.index));
  });

  els.noteButtons.addEventListener('keydown', (event) => {
    const keys = ['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown', 'Home', 'End'];
    if (!keys.includes(event.key)) return;
    const count = state.data ? state.data.notes.length : 0;
    if (!count) return;
    event.preventDefault();
    const current = state.selected !== null ? state.selected : 0;
    let next = current;
    if (event.key === 'ArrowLeft' || event.key === 'ArrowUp') next = (current - 1 + count) % count;
    if (event.key === 'ArrowRight' || event.key === 'ArrowDown') next = (current + 1) % count;
    if (event.key === 'Home') next = 0;
    if (event.key === 'End') next = count - 1;
    selectNote(next, { focusButton: true });
  });

  loadSample('normal');
})();
