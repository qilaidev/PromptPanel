// Library and reference results use the same terms and show the original spelling.
function parseEntryQuery(raw) {
  const terms = new Set();
  let tag = '';
  for (const word of raw.trim().toLowerCase().split(/\s+/)) {
    if (!tag && word.length > 1 && /^[#＃]/.test(word)) tag = word.slice(1);
    else if (word) terms.add(word);
  }
  return { terms: [...terms], tag };
}

function matchesEntryQuery(item, query) {
  if (!query.tag && !query.terms.length) return true;
  const tags = item.tags || [];
  if (query.tag && !tags.some(t => String(t).toLowerCase().includes(query.tag))) return false;
  const title = (item.title || '').toLowerCase();
  // Avoid copying a long body when the title and tags already cover every word.
  let body;
  for (const term of query.terms) {
    if (title.includes(term) || tags.some(t => String(t).toLowerCase().includes(term))) continue;
    if (body === undefined) body = (item.content || '').toLowerCase();
    if (!body.includes(term)) return false;
  }
  return true;
}

// Only slice complete UTF-16 code points. The full value remains available for editing and copying.
function excerpt(text, start, limit = 240) {
  if (start > 0 && text.codePointAt(start - 1) > 0xffff) start--;
  let end = start + limit;
  if (end < text.length && text.codePointAt(end - 1) > 0xffff) end--;
  return (start > 0 ? '…' : '') + text.slice(start, end);
}

function autoEntryTitle(content) {
  return excerpt(content.trimStart(), 0, 28).split(/\r?\n/, 1)[0].trimEnd();
}

// Lowercasing can expand a letter (e.g. İ). Map back to original offsets
// before slicing, including when the next character is an emoji.
function matchRange(text, query) {
  if (!query) return null;
  const folded = text.toLowerCase();
  const hit = folded.indexOf(query);
  if (hit < 0) return null;
  if (folded.length === text.length) return [hit, hit + query.length];
  let start = 0, end = 0, offset = 0;
  for (const point of text) {
    if (offset <= hit) start = end;
    end += point.length;
    offset += point.toLowerCase().length;
    if (offset >= hit + query.length) break;
  }
  return [start, end];
}

function nearMatch(text, query, lead) {
  const match = matchRange(text, query);
  if (!match || match[0] <= lead) return excerpt(text, 0);
  const hit = match[0];
  const context = text.slice(hit - 5, hit).replace(/^[\s\S]*[。！？\r\n]/, '').replace(/^[\s、，；]+/, '');
  return excerpt(text, hit - context.length);
}

function highlight(value, query) {
  const text = String(value || '');
  const match = matchRange(text, query);
  if (!match) return escapeHtml(text);
  const [index, end] = match;
  return escapeHtml(text.slice(0, index)) + '<mark>' + escapeHtml(text.slice(index, end)) + '</mark>' + escapeHtml(text.slice(end));
}

function entrySnippet(content, title, query) {
  let raw = String(content || '').trimStart();
  const lineEnd = raw.indexOf('\n');
  const firstLine = lineEnd < 0 ? raw : raw.slice(0, lineEnd);
  // Skip auto-titles in the excerpt only. Normalize whitespace after bounding the excerpt.
  if (firstLine.trimEnd() === title.trim()) {
    raw = lineEnd < 0 ? '' : raw.slice(lineEnd + 1).trimStart();
  } else if (!query && title.length === 28 && firstLine.startsWith(title)) {
    return excerpt(raw, title.length).replace(/\s+/g, ' ').trim();
  }
  return nearMatch(raw, query, 8).replace(/\s+/g, ' ').trim();
}

// Prefer a second word in the body over repeating a hit in the title.
function entryPresentation(item, query, compact = false) {
  const title = item.title || String(item.content || '').split('\n', 1)[0];
  const heading = query.terms.length ? title.toLowerCase() : '';
  const titleHit = query.terms.find(term => heading.includes(term));
  // A tag-only match must not hide a later word that explains a body hit.
  const tags = item.tags || [];
  const findTag = term => tags.find(t => String(t).toLowerCase().includes(term));
  let tagHit = query.tag, detailHit;
  for (const term of query.terms) {
    if (heading.includes(term)) continue;
    if (findTag(term)) tagHit = tagHit || term;
    else detailHit = detailHit || term;
    if (tagHit && detailHit) break;
  }
  const preview = compact && !detailHit && !tagHit ? '' : entrySnippet(item.content, title, detailHit);
  const tag = tagHit && findTag(tagHit);
  return {
    title,
    heading: highlight(nearMatch(title, titleHit, 11), titleHit),
    preview: highlight(preview, detailHit),
    tag: tag ? '#' + highlight(nearMatch(tag, tagHit, 4), tagHit) : '',
    match: !!(detailHit || tag)
  };
}
