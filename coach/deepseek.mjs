const ENDPOINT = 'https://api.deepseek.com/chat/completions';

export async function generateExercise(finding, apiKey, model, daily = false) {
  const response = await fetch(ENDPOINT, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${apiKey}`,
      'Content-Type': 'application/json',
    },
    signal: AbortSignal.timeout(12000),
    redirect: 'error',
    body: JSON.stringify({
      model,
      thinking: { type: 'disabled' },
      response_format: { type: 'json_object' },
      max_tokens: daily ? 450 : 220,
      messages: [
        {
          role: 'system',
          content: daily ? '你是声乐教练。根据最近练习次数 attempts、偏差出现次数 occurrences、目标 MIDI 音和同类演唱的首末分数变化设计三步练习。' +
            'pitch 偏差为音分，负为偏低。rhythm 为起音、duration 为时值，单位毫秒，负为提前或唱短。missing 是未命中，steady 是巩固。' +
            '只返回 JSON，warmup 为目标音轻哼两次的提示，focus 为带相邻音的慢练，review 为完整复唱提示。' +
            '每项简体中文一句、最多60字，不写分数、百分比或速度数字。percent 仅取数字75或90，改善明显时选90。' :
            '你是面向初学者的声乐练习教练。根据给定的一项检测结果，给一个可以马上做的练习。' +
            '练习内容可能是音阶或自选曲谱。noteIndex 是从 1 开始的音符位置。pitch 的 delta 单位是音分，正为偏高。' +
            'rhythm 的 delta 单位是毫秒，正为晚进，负为早进。duration 单位也是毫秒，正为唱长，负为唱短，针对收声和保持拍数练习。' +
            'missing 表示未匹配到音符，steady 表示主要偏差在阈值内。' +
            'guided 为 false 时，节奏参照第一个匹配音。只写练法，避免重复数据或推测原因。' +
            'target 是可选的实际目标音名，缺失时禁止猜测音名。根据偏差选择训练范围及速度。' +
            'scope 取 single（单音练习）或 context（带相邻音），percent 取原速的 75 或 90。' +
            '速度由播放器计算，exercise 不写 BPM、拍速数值或百分比，只描述动作。' +
            '用户可以点击试听，不一定有乐器。节奏问题优先带相邻音。练法要和所选范围相符。' +
            '简体中文一到两句，不超过 80 字。只输出 JSON，' +
            '例如 {"exercise":"听清第三个音，慢速跟唱一次并保持音高稳定。","scope":"single","percent":75}。',
        },
        { role: 'user', content: JSON.stringify(finding) },
      ],
    }),
  });
  if (!response.ok) {
    throw new Error(`DeepSeek HTTP ${response.status}`);
  }
  const completion = await response.json();
  if (!daily) return parseExercise(completion);
  const data = JSON.parse(completion.choices?.[0]?.message?.content ?? 'null');
  if (![75,90].includes(data?.percent) || ['warmup','focus','review'].some(k =>
    typeof data[k] !== 'string' || !data[k].trim() || data[k].length > 100 || /https?:|\d+\s*(%|bpm)/i.test(data[k]))) {
    throw new Error('Invalid training plan');
  }
  return { warmup:data.warmup.trim(), focus:data.focus.trim(), review:data.review.trim(), percent:data.percent };
}

export function dailyEvidence(value) {
  const int = (x, min, max) => Number.isInteger(x) && x >= min && x <= max;
  if (!value || !int(value.attempts,1,30) || !int(value.occurrences,0,value.attempts) ||
      !int(value.comparable,1,value.attempts) || !int(value.midi,0,127) || !int(value.delta,-61000,61000) ||
      !['pitch','rhythm','duration','missing','steady'].includes(value.kind) ||
      ![value.pitchChange,value.rhythmChange].every(x=>x===null || int(x,-100,100))) return null;
  const {attempts,occurrences,comparable,midi,delta,kind,pitchChange,rhythmChange} = value;
  return {attempts,occurrences,comparable,midi,delta,kind,pitchChange,rhythmChange};
}

export function parseExercise(completion) {
  const content = completion.choices?.[0]?.message?.content;
  const result = typeof content === 'string' ? JSON.parse(content) : null;
  // The player alone knows the final speed after score-duration limits.
  const exercise = typeof result?.exercise === 'string' ? result.exercise.trim()
    .replace(/(?:原速的\s*)?\d+(?:\.\d+)?\s*(?:bpm|拍速|拍\s*[/／]\s*分(?:钟)?|[%％])|每分钟\s*\d+\s*拍/gi, '示范速度') : '';
  if (!exercise || exercise.length > 120) {
    throw new Error('DeepSeek returned an invalid exercise');
  }
  if (['single', 'context'].includes(result.scope) && [75, 90].includes(result.percent)) {
    return { exercise, scope: result.scope, percent: result.percent };
  }
  return { exercise };
}
