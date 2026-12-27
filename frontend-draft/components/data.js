// Synthetic content only. Edits stay in memory for the life of this page.
const groups = {
  all: '全部内容', inbox: '速记与待办', general: '通用项目', dev: '开发与代码审查',
  writing: '产品与写作', panel: 'PromptPanel', studio: '工作室网站'
};
const kinds = { prompt: '提示词', code: '代码', reply: '回复', note: '便签', todo: '待办' };
const symbols = { prompt: 'chat', code: 'code', reply: 'reply', note: 'doc', todo: 'todo' };
const entries = [
  ['代码审查清单', 'prompt', 'dev', ['工程', '审查'], 42,
    '请帮我审查这次改动，优先找出会影响用户的错误。\n\n先看这三个问题\n\n1. 数据在保存失败或并发写入时会不会丢失？\n2. 键盘操作与鼠标操作的结果是否一致？\n3. 旧版用户升级后能否继续使用原来的配置？\n\n每个问题都请写明文件位置、复现步骤和最小修复方案。最后列出还需要手动验证的场景。', true],
  ['每周进度摘要', 'reply', 'general', ['周报'], 31, '本周完成了哪些工作？列出可验证的成果、遗留问题和下周优先处理的事。', true],
  ['发布前复查', 'todo', 'inbox', ['发布'], 16, '检查深浅色、最小窗口和旧版升级。'],
  ['查看最近的提交', 'code', 'dev', ['Git'], 15, 'git log --oneline --decorate -10'],
  ['用户访谈提纲', 'prompt', 'writing', ['访谈'], 13, '从用户上一次具体的使用经历开始，追问遇到了什么问题、尝试过哪些办法。'],
  ['同步问题回复', 'reply', 'panel', ['同步', '支持'], 12, '请先确认两台设备显示的同步版本。保留本机数据，暂时不要卸载应用。'],
  ['整理会议记录', 'prompt', 'general', ['会议'], 10, '把会议记录分成决定、待确认的问题和行动项。行动项写明负责人和截止时间。'],
  ['导航改版讨论', 'note', 'studio', ['设计'], 9, '导航改版讨论\n先整理最常访问的页面，再验证窄屏菜单。'],
  ['搜索体验回归', 'todo', 'panel', ['测试'], 8, '用正文末尾的一句话搜索，检查能否在摘要中看到关键词。'],
  ['构建与测试', 'code', 'panel', ['工程', '测试'], 6, 'swift build && swift test'],
  ['精简帮助文档', 'prompt', 'writing', ['写作'], 5, '保留步骤、前置条件和错误提示，每段只说明一个操作。'],
  ['跟进演示时间', 'todo', 'inbox', ['会议'], 3, '与设计同事确认周二的演示时间。'],
  ['移动端快捷操作', 'note', 'panel', ['设计'], 2, '在列表右侧直接复制。左滑删除后可撤销。'],
  ['更新图标', 'todo', 'studio', ['设计'], 1, '导出各个尺寸的图标并检查清晰度。']
].map(([title, kind, group, tags, uses, content, pinned], i) =>
  ({ id: i + 1, title, kind, group, tags, uses, content, pinned: !!pinned, done: false }));
