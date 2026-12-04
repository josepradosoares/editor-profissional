// PT-BR dictionary (field fragmentation, key = Chinese original text). Data files are exempt from the upper limit of row count.
// Source: src/editor/types.ts UI label of top-level constant (the constant body remains in Chinese, and the usage package is t(label)).
// The dynamic label v1 of undo historical/project data stored in reduce/store does not enter i18n (see the scanning rules).
export default {
  // ZOOM_SHAPE_LABELS
  '冲击': 'Impacto',
  '推进拉回': 'Aproximar e afastar',
  '慢推': 'Aproximação lenta',
  '瞬时': 'Instantâneo',
  '拉远': 'Afastar',
  '缓入推近': 'Aproximação suave',
  '弹性推近': 'Aproximação elástica',
  '快切推近': 'Aproximação rápida',
  '心跳脉冲': 'Pulso',
  '甩入推近': 'Aproximação com chicote',
  // TRANSITION_LABELS
  '推进转场': 'Zoom de antecipação',
  '白色划线转场': 'Corte com linha limpa',
  '叠化转场': 'Dissolução cruzada',
  '闪黑转场': 'Escurecer',
  '闪白转场': 'Flash',
  '冲击抖动转场': 'Tremor de impacto',
  '叠加转场': 'Mesclagem de luminância',
  '光溶转场': 'Dissolução orgânica',
  '翻页转场': 'Virada de página',
  '焦点转场': 'Mudança de foco',
  '柔化擦除转场': 'Varredura suave',
  '甩镜转场': 'Chicote',
  '圆形擦除转场': 'Varredura circular',
  '人声分离失败，未修改任何片段。': 'Falha ao isolar a voz; nenhum clipe foi modificado.',
  '响度分析失败，未修改任何片段。': 'Falha na análise de loudness; nenhum clipe foi modificado.',
  '所选片段的源素材已变化，旧的人声分离结果已丢弃。请重试。': 'A mídia de origem mudou; o resultado anterior do isolamento de voz foi descartado. Tente novamente.',
} as Record<string, string>;
