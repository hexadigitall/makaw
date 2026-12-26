(() => {
  try { document.execCommand('defaultParagraphSeparator', false, 'p'); } catch (_) {}
  try { document.execCommand('styleWithCSS', false, false); } catch (_) {}

  const post = (obj) => {
    if (window.chrome && window.chrome.webview) {
      window.chrome.webview.postMessage(obj);
    }
  };

  const docBody = document.getElementById('doc-body');
  const pageSheet = document.getElementById('page-sheet');
  const headerEl = document.getElementById('page-header-text');
  const footerEl = document.getElementById('page-footer-text');
  const pageNumBadge = document.getElementById('page-number-badge');
  const rulerTicks = document.getElementById('ruler-ticks');
  const footnotesBand = document.getElementById('footnotes-band');

  let imageMap = Object.create(null);
  let currentFootnoteDefs = '';
  let currentBibComment = '';
  let currentLayout = {
    paperSize: 'Letter',
    orientation: 'Portrait',
    marginTopIn: 1.0,
    marginBottomIn: 1.0,
    marginLeftIn: 1.0,
    marginRightIn: 1.0,
    columns: 1,
    defaultFontFamily: 'Calibri',
    defaultFontSizePt: 11.0,
    lineSpacing: 1.15,
    spaceBeforePt: 0.0,
    spaceAfterPt: 8.0,
    firstLineIndentIn: 0.0,
    defaultAlignment: 'left',
    headerText: '',
    footerText: '',
    showPageNumbers: false,
    differentFirstPage: false,
    preset: 'Standard'
  };
  let isApplyingHost = false;
  let changeTimer = null;
  let hfEditingEl = null;
  let docReadOnly = false;

  function paperInches(layout) {
    let w = 8.5, h = 11.0;
    if (layout.paperSize === 'A4') { w = 8.27; h = 11.69; }
    else if (layout.paperSize === 'Legal') { w = 8.5; h = 14.0; }
    return layout.orientation === 'Landscape' ? { w: h, h: w } : { w, h };
  }

  function applyLayoutToDom(layout) {
    currentLayout = Object.assign({}, currentLayout, layout || {});
    const { w, h } = paperInches(currentLayout);
    const root = document.documentElement.style;
    root.setProperty('--page-w', `${w}in`);
    root.setProperty('--page-min-h', `${h}in`);
    root.setProperty('--margin-t', `${currentLayout.marginTopIn}in`);
    root.setProperty('--margin-r', `${currentLayout.marginRightIn}in`);
    root.setProperty('--margin-b', `${currentLayout.marginBottomIn}in`);
    root.setProperty('--margin-l', `${currentLayout.marginLeftIn}in`);
    root.setProperty('--cols', `${Math.max(1, Math.min(2, currentLayout.columns || 1))}`);
    root.setProperty('--font-family', `'${currentLayout.defaultFontFamily || 'Calibri'}', 'Segoe UI', serif`);
    root.setProperty('--font-size', `${currentLayout.defaultFontSizePt || 11}pt`);
    root.setProperty('--line-height', `${currentLayout.lineSpacing || 1.15}`);
    root.setProperty('--space-before', `${currentLayout.spaceBeforePt || 0}pt`);
    root.setProperty('--space-after', `${currentLayout.spaceAfterPt ?? 8}pt`);
    root.setProperty('--first-indent', `${currentLayout.firstLineIndentIn || 0}in`);

    document.body.classList.remove('preset-apa', 'preset-mla', 'preset-chicago', 'preset-ieee', 'preset-cover');
    if (currentLayout.preset === 'Apa7th') document.body.classList.add('preset-apa');
    else if (currentLayout.preset === 'Mla9') document.body.classList.add('preset-mla');
    else if (currentLayout.preset === 'Chicago') document.body.classList.add('preset-chicago');
    else if (currentLayout.preset === 'Ieee') document.body.classList.add('preset-ieee');
    else if (currentLayout.preset === 'UniversityCover') document.body.classList.add('preset-cover');

    document.body.classList.toggle('first-page-unnumbered', !!currentLayout.differentFirstPage);

    // Never clobber header/footer text mid-edit (caret loss on host layout apply).
    if (hfEditingEl !== headerEl) headerEl.textContent = currentLayout.headerText || '';
    if (hfEditingEl !== footerEl) footerEl.textContent = currentLayout.footerText || '';
    pageNumBadge.style.display = currentLayout.showPageNumbers ? 'inline' : 'none';

    const innerIn = Math.max(1, Math.round(w - currentLayout.marginLeftIn - currentLayout.marginRightIn));
    let ticksHtml = '';
    for (let i = 1; i <= innerIn; i++) ticksHtml += `<span>${i}"</span>`;
    rulerTicks.innerHTML = ticksHtml;

    let styleEl = document.getElementById('makaw-print-page-rule');
    if (!styleEl) {
      styleEl = document.createElement('style');
      styleEl.id = 'makaw-print-page-rule';
      document.head.appendChild(styleEl);
    }
    styleEl.textContent = `@page { size: ${w}in ${h}in; margin: ${currentLayout.marginTopIn}in ${currentLayout.marginRightIn}in ${currentLayout.marginBottomIn}in ${currentLayout.marginLeftIn}in; }`;
  }

  function escapeHtml(s) {
    return (s || '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function unescapeAttr(s) {
    return (s || '')
      .replace(/&quot;/g, '"')
      .replace(/&gt;/g, '>')
      .replace(/&lt;/g, '<')
      .replace(/&amp;/g, '&');
  }

  function formatInlineToHtml(raw) {
    let cleanRaw = (raw || '').replace(/<!--\s*(?:no-?indent|align:[^>]*|vspace:[^>]*)-->/gi, '');
    let s = escapeHtml(cleanRaw);
    s = s.replace(/\$([^$\n]+)\$/g, '<span class="makaw-math-inline" contenteditable="false" data-tex="$1">$1</span>');
    s = s.replace(/\[\^(\d+)\]/g, '<sup class="makaw-fn-ref" data-fn-id="$1" title="Footnote $1">[$1]</sup>');
    s = s.replace(/`([^`]+)`/g, '<code class="makaw-inline-code">$1</code>');
    s = s.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
    s = s.replace(/\*([^*]+)\*/g, '<em>$1</em>');
    s = s.replace(/~~([^~]+)~~/g, '<del>$1</del>');
    s = s.replace(/&lt;u&gt;([\s\S]*?)&lt;\/u&gt;/gi, '<u>$1</u>');
    s = s.replace(/&lt;sup&gt;([\s\S]*?)&lt;\/sup&gt;/gi, '<sup>$1</sup>');
    s = s.replace(/&lt;sub&gt;([\s\S]*?)&lt;\/sub&gt;/gi, '<sub>$1</sub>');
    s = s.replace(/&lt;span style=&quot;([^&]+)&quot;&gt;([\s\S]*?)&lt;\/span&gt;/gi, '<span style="$1">$2</span>');
    s = s.replace(/\[([^\]]+)\]\((https?:\/\/[^)]+|mailto:[^)]+)\)/g, '<a href="$2">$1</a>');
    return s;
  }

  function sanitizeSvg(rawSvg) {
    let s = (rawSvg || '').replace(/<\?xml[\s\S]*?\?>/gi, '').trim();
    s = s.replace(/<script[\s\S]*?<\/script>/gi, '');
    s = s.replace(/<foreignObject[\s\S]*?<\/foreignObject>/gi, '');
    s = s.replace(/<iframe[\s\S]*?<\/iframe>/gi, '');
    s = s.replace(/\son[a-z]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)/gi, '');
    s = s.replace(/(href|xlink:href)\s*=\s*["']\s*javascript:[^"']*["']/gi, '');
    const m = s.match(/<svg[\s\S]*<\/svg>/i);
    return m ? m[0] : '';
  }

  function extractSvgTitle(svgHtml) {
    const m = (svgHtml || '').match(/<title[^>]*>([\s\S]*?)<\/title>/i);
    return m ? m[1].trim() : 'Diagram / Graph';
  }

  function hydrateMathAndFootnotes(footnotes) {
    if (window.MakawMath2D) {
      docBody.querySelectorAll('.makaw-math-block, .makaw-math-inline').forEach((el) => {
        const tex = el.getAttribute('data-tex') || el.textContent || '';
        const isBlock = el.classList.contains('makaw-math-block');
        try {
          const mathEl = window.MakawMath2D.renderToMathElement(tex, isBlock);
          el.textContent = '';
          el.appendChild(mathEl);
        } catch (_) {
          el.textContent = tex;
        }
      });
    }
    if (footnotesBand) {
      if (footnotes && footnotes.length > 0) {
        footnotesBand.hidden = false;
        footnotesBand.innerHTML = footnotes
          .map(fn => `<div class="makaw-fn-item" data-fn-id="${escapeHtml(fn.id)}"><strong>[${escapeHtml(fn.id)}]</strong> <span class="makaw-fn-text" contenteditable="true">${escapeHtml(fn.text)}</span></div>`)
          .join('');
      } else {
        footnotesBand.hidden = true;
        footnotesBand.innerHTML = '';
      }
    }
  }

  if (footnotesBand) {
    footnotesBand.addEventListener('input', () => {
      if (isApplyingHost || docReadOnly) return;
      const lines = [];
      footnotesBand.querySelectorAll('.makaw-fn-item').forEach((item) => {
        const id = item.getAttribute('data-fn-id') || '';
        const txt = (item.querySelector('.makaw-fn-text')?.textContent || '').replace(/\s+/g, ' ').trim();
        if (id && txt) lines.push(`[^${id}]: ${txt}`);
      });
      currentFootnoteDefs = lines.join('\n');
      scheduleEmitChange();
    });
  }

  if (pageSheet) {
    pageSheet.addEventListener('mousedown', (ev) => {
      if (docReadOnly) return;
      if (ev.target === pageSheet) {
        ev.preventDefault();
        docBody.focus();
        try {
          const sel = window.getSelection();
          const last = [...docBody.childNodes].reverse().find(n => n.nodeType === 1 && n.getAttribute('contenteditable') !== 'false') || docBody;
          const r = document.createRange();
          r.selectNodeContents(last);
          r.collapse(false);
          sel.removeAllRanges();
          sel.addRange(r);
        } catch (_) {}
      }
    });
  }

  function markupToHtml(markup) {
    let clean = (markup || '')
      .replace(/\r\n/g, '\n')
      .replace(/\r/g, '\n')
      .replace(/<!--\s*makaw-layout:\s*\{[\s\S]*?\}\s*-->\s*/g, '');
    currentBibComment = '';
    const bibMatch = clean.match(/<!--\s*makaw:bib=[\s\S]*?-->/);
    if (bibMatch) {
      currentBibComment = bibMatch[0];
      clean = clean.replace(/<!--\s*makaw:bib=[\s\S]*?-->\s*/g, '');
    }
    const rawLines = clean.split('\n');
    const lines = [];
    const footnotes = [];
    const fnLines = [];
    for (const ln of rawLines) {
      const fm = ln.trim().match(/^\[\^(\d+)\]:\s*(.+)$/);
      if (fm) {
        footnotes.push({ id: fm[1], text: fm[2] });
        fnLines.push(ln.trim());
      } else {
        lines.push(ln);
      }
    }
    currentFootnoteDefs = fnLines.join('\n');
    const out = [];
    let i = 0;
    let pendingAlign = '';
    let pendingNoIndent = false;
    let inRefSection = false;

    while (i < lines.length) {
      let trimmed = lines[i].trim();
      while (trimmed) {
        const am = trimmed.match(/^<!--\s*align:(left|center|right|justify)\s*-->\s*/i);
        if (am) { pendingAlign = am[1].toLowerCase(); trimmed = trimmed.slice(am[0].length).trim(); continue; }
        const nim = trimmed.match(/^<!--\s*no-?indent\s*-->\s*/i);
        if (nim) { pendingNoIndent = true; trimmed = trimmed.slice(nim[0].length).trim(); continue; }
        break;
      }
      if (!trimmed) { i++; continue; }

      const vspaceMatch = trimmed.match(/^<!--\s*vspace:(\d+)\s*-->$/i);
      if (vspaceMatch) {
        const linesCount = Math.max(1, Math.min(10, parseInt(vspaceMatch[1], 10) || 1));
        out.push(`<div class="makaw-vspace" contenteditable="false" data-lines="${linesCount}" style="height:${(linesCount * 1.1).toFixed(1)}em"></div>`);
        i++;
        continue;
      }

      if (/^<!--\s*pagebreak\s*-->$/i.test(trimmed)) {
        out.push('<div class="makaw-pagebreak" contenteditable="false">— Page Break —</div>');
        inRefSection = false;
        pendingNoIndent = false;
        i++;
        continue;
      }

      if (trimmed === '---' || trimmed === '***' || trimmed === '___') {
        out.push('<hr />');
        i++;
        continue;
      }

      if (trimmed.startsWith('```')) {
        const lang = trimmed.slice(3).trim() || 'code';
        const codeLines = [];
        i++;
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          codeLines.push(lines[i]);
          i++;
        }
        i++;
        const rawBlock = codeLines.join('\n');
        const langLower = lang.toLowerCase();
        if ((langLower === 'svg' || langLower === 'xml' || langLower === 'html' || langLower === 'code') && /<svg[\s\S]*<\/svg>/i.test(rawBlock)) {
          const cleanSvg = sanitizeSvg(rawBlock);
          if (cleanSvg) {
            const cap = extractSvgTitle(cleanSvg);
            out.push(`<figure class="makaw-figure makaw-svg-figure" contenteditable="false" data-svg="${escapeHtml(cleanSvg)}"><div class="makaw-svg-host">${cleanSvg}</div><figcaption>${escapeHtml(cap)}</figcaption></figure>`);
            continue;
          }
        }
        out.push(`<pre class="makaw-code" data-lang="${escapeHtml(lang)}">${escapeHtml(rawBlock)}</pre>`);
        continue;
      }

      if (/^<svg\b/i.test(trimmed)) {
        const svgLines = [lines[i]];
        i++;
        if (!/<\/svg>/i.test(svgLines[0])) {
          while (i < lines.length) {
            svgLines.push(lines[i]);
            if (/<\/svg>/i.test(lines[i])) { i++; break; }
            i++;
          }
        }
        const cleanSvg = sanitizeSvg(svgLines.join('\n'));
        if (cleanSvg) {
          const cap = extractSvgTitle(cleanSvg);
          out.push(`<figure class="makaw-figure makaw-svg-figure" contenteditable="false" data-svg="${escapeHtml(cleanSvg)}"><div class="makaw-svg-host">${cleanSvg}</div><figcaption>${escapeHtml(cap)}</figcaption></figure>`);
          continue;
        }
      }

      if (trimmed.startsWith('$$')) {
        const eq = [];
        if (trimmed.length > 4 && trimmed.endsWith('$$')) {
          eq.push(trimmed.slice(2, -2).trim());
          i++;
        } else {
          eq.push(trimmed.slice(2));
          i++;
          while (i < lines.length) {
            const c = lines[i].trim();
            i++;
            if (c.endsWith('$$')) { eq.push(c.slice(0, -2)); break; }
            eq.push(c);
          }
        }
        const tex = eq.join(' ').trim();
        out.push(`<div class="makaw-math-block" contenteditable="false" data-tex="${escapeHtml(tex)}">${escapeHtml(tex)}</div>`);
        continue;
      }

      const imgMatch = trimmed.match(/^!\[([^\]]*)\]\(([^)]+)\)$/);
      if (imgMatch) {
        const rawAlt = imgMatch[1];
        const src = imgMatch[2].trim();
        let caption = rawAlt, width = 85, align = 'center';
        if (rawAlt.includes('|')) {
          const parts = rawAlt.split('|');
          caption = parts[0].trim();
          for (let p = 1; p < parts.length; p++) {
            const tok = parts[p].trim();
            if (/^width=/i.test(tok)) width = Math.max(10, Math.min(100, parseInt(tok.slice(6), 10) || 85));
            else if (/^align=/i.test(tok)) align = tok.slice(6).toLowerCase();
          }
        }
        let imgKey = src;
        let dataSrc = src;
        if (src.startsWith('makaw-img://')) {
          imgKey = src.slice('makaw-img://'.length);
          dataSrc = imageMap[imgKey] || '';
        }
        out.push(`<figure class="makaw-figure" contenteditable="false" data-img-key="${escapeHtml(imgKey)}" data-width="${width}" data-align="${align}"><img src="${dataSrc}" style="width:${width}%" alt="${escapeHtml(caption)}" /><figcaption contenteditable="true">${escapeHtml(caption)}</figcaption></figure>`);
        i++;
        continue;
      }

      if (trimmed.startsWith('|') && trimmed.endsWith('|')) {
        const tblRows = [];
        while (i < lines.length && lines[i].trim().startsWith('|') && lines[i].trim().endsWith('|')) {
          const rLine = lines[i].trim();
          const sepTest = rLine.replace(/[|\-:\s]/g, '');
          if (sepTest.length > 0) {
            tblRows.push(rLine.slice(1, -1).split('|').map(c => c.trim()));
          }
          i++;
        }
        if (tblRows.length > 0) {
          let tHtml = '<table><thead><tr>';
          tblRows[0].forEach(c => { tHtml += `<th>${formatInlineToHtml(c)}</th>`; });
          tHtml += '</tr></thead><tbody>';
          for (let r = 1; r < tblRows.length; r++) {
            tHtml += '<tr>';
            tblRows[r].forEach(c => { tHtml += `<td>${formatInlineToHtml(c)}</td>`; });
            tHtml += '</tr>';
          }
          tHtml += '</tbody></table>';
          out.push(tHtml);
        }
        continue;
      }

      const alignAttr = pendingAlign ? ` style="text-align:${pendingAlign}" data-align="${pendingAlign}"` : '';
      const consumedAlign = pendingAlign;
      pendingAlign = '';

      if (trimmed.startsWith('#### ')) { inRefSection = false; pendingNoIndent = false; out.push(`<h4${alignAttr}>${formatInlineToHtml(trimmed.slice(5))}</h4>`); i++; continue; }
      if (trimmed.startsWith('### ')) { inRefSection = false; pendingNoIndent = false; out.push(`<h3${alignAttr}>${formatInlineToHtml(trimmed.slice(4))}</h3>`); i++; continue; }
      if (trimmed.startsWith('## ')) {
        pendingNoIndent = false;
        const h2Title = trimmed.slice(3).trim();
        const isRefHead = /^(references|works cited|bibliography)$/i.test(h2Title);
        const isCenterAcademicHead = isRefHead || /^abstract$/i.test(h2Title);
        inRefSection = isRefHead;
        const h2Class = isCenterAcademicHead ? ' class="makaw-ref-heading"' : '';
        out.push(`<h2${h2Class}${alignAttr}>${formatInlineToHtml(h2Title)}</h2>`);
        i++;
        continue;
      }
      if (trimmed.startsWith('# ')) { inRefSection = false; pendingNoIndent = false; out.push(`<h1${alignAttr}>${formatInlineToHtml(trimmed.slice(2))}</h1>`); i++; continue; }
      if (trimmed.startsWith('> ')) { pendingNoIndent = false; out.push(`<blockquote>${formatInlineToHtml(trimmed.slice(2))}</blockquote>`); i++; continue; }

      if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
        pendingNoIndent = false;
        let ul = '<ul>';
        while (i < lines.length) {
          const l = lines[i].trim();
          if (l.startsWith('- [x] ') || l.startsWith('- [X] ')) {
            ul += `<li class="makaw-task" data-checked="true">☑ ${formatInlineToHtml(l.slice(6))}</li>`;
            i++;
          } else if (l.startsWith('- [ ] ')) {
            ul += `<li class="makaw-task" data-checked="false">☐ ${formatInlineToHtml(l.slice(6))}</li>`;
            i++;
          } else if (l.startsWith('- ') || l.startsWith('* ')) {
            ul += `<li>${formatInlineToHtml(l.slice(2))}</li>`;
            i++;
          } else break;
        }
        ul += '</ul>';
        out.push(ul);
        continue;
      }

      if (/^\d+\.\s+/.test(trimmed)) {
        let ol = '<ol>';
        while (i < lines.length && /^\d+\.\s+/.test(lines[i].trim())) {
          ol += `<li>${formatInlineToHtml(lines[i].trim().replace(/^\d+\.\s+/, ''))}</li>`;
          i++;
        }
        ol += '</ol>';
        out.push(ol);
        continue;
      }

      const clsList = [];
      if (inRefSection && currentLayout.preset !== 'Ieee') clsList.push('makaw-hanging-ref');
      else if (pendingNoIndent && consumedAlign !== 'center') clsList.push('makaw-no-indent');
      pendingNoIndent = false;
      const clsAttr = clsList.length > 0 ? ` class="${clsList.join(' ')}"` : '';
      out.push(`<p${clsAttr}${alignAttr}>${formatInlineToHtml(trimmed)}</p>`);
      i++;
    }

    return out.length > 0 ? out.join('\n') : '<p><br></p>';
  }

  function inlineDomToMarkup(node) {
    if (node.nodeType === Node.TEXT_NODE) return node.nodeValue || '';
    if (node.nodeType !== Node.ELEMENT_NODE) return '';
    const el = node;
    const tag = el.tagName.toLowerCase();
    if (tag === 'br') return ' ';
    if (el.classList.contains('makaw-math-inline')) {
      return `$${unescapeAttr(el.getAttribute('data-tex') || el.textContent || '')}$`;
    }
    if (el.classList.contains('makaw-fn-ref')) {
      const fnId = el.getAttribute('data-fn-id') || '1';
      return `[^${fnId}]`;
    }
    let inner = '';
    for (const child of el.childNodes) inner += inlineDomToMarkup(child);
    if (tag === 'strong' || tag === 'b') return inner ? `**${inner}**` : '';
    if (tag === 'em' || tag === 'i') return inner ? `*${inner}*` : '';
    if (tag === 'u') return inner ? `<u>${inner}</u>` : '';
    if (tag === 'del' || tag === 's' || tag === 'strike') return inner ? `~~${inner}~~` : '';
    if (tag === 'sup') return inner ? `<sup>${inner}</sup>` : '';
    if (tag === 'sub') return inner ? `<sub>${inner}</sub>` : '';
    if (tag === 'code') return inner ? `\`${inner}\`` : '';
    if (tag === 'a') return `[${inner}](${el.getAttribute('href') || ''})`;
    if (tag === 'span' && el.getAttribute('style')) {
      const kept = [];
      if (el.style.color) {
        const c = el.style.color.replace(/\s+/g, '').toLowerCase();
        if (c && c !== '#111827' && c !== 'rgb(17,24,39)' && c !== 'rgb(15,23,42)' && c !== 'rgb(30,41,59)' && c !== 'rgb(0,0,0)' && c !== 'inherit') {
          kept.push(`color:${el.style.color}`);
        }
      }
      if (el.style.backgroundColor && el.style.backgroundColor !== 'transparent' && el.style.backgroundColor !== 'rgba(0, 0, 0, 0)' && el.style.backgroundColor !== 'inherit') {
        kept.push(`background:${el.style.backgroundColor}`);
      } else if (el.style.background && el.style.background !== 'transparent') {
        kept.push(`background:${el.style.background}`);
      }
      return kept.length > 0 ? `<span style="${kept.join(';')}">${inner}</span>` : inner;
    }
    return inner;
  }

  function domToMarkup() {
    const blocks = [];
    for (const child of docBody.childNodes) {
      if (child.nodeType === Node.TEXT_NODE) {
        const txt = (child.nodeValue || '').trim();
        if (txt) blocks.push(txt);
        continue;
      }
      if (child.nodeType !== Node.ELEMENT_NODE) continue;
      const el = child;
      const tag = el.tagName.toLowerCase();

      if (el.classList.contains('makaw-pagebreak')) { blocks.push('<!-- pagebreak -->'); continue; }
      if (el.classList.contains('makaw-vspace')) {
        const linesCount = Math.max(1, Math.min(10, parseInt(el.getAttribute('data-lines') || '2', 10) || 2));
        blocks.push(`<!-- vspace:${linesCount} -->`);
        continue;
      }
      if (tag === 'hr') { blocks.push('---'); continue; }
      if (el.classList.contains('makaw-math-block')) {
        const tex = (el.getAttribute('data-tex') || el.textContent || '').trim();
        if (tex) blocks.push(`$$\n${tex}\n$$`);
        continue;
      }
      if (tag === 'pre') {
        const lang = el.getAttribute('data-lang') || 'text';
        const code = (el.textContent || '').replace(/\r\n/g, '\n').replace(/\r/g, '\n');
        blocks.push(`\`\`\`${lang}\n${code}\n\`\`\``);
        continue;
      }
      if (tag === 'figure') {
        if (el.classList.contains('makaw-svg-figure')) {
          const rawSvg = unescapeAttr(el.getAttribute('data-svg') || el.querySelector('.makaw-svg-host')?.innerHTML || '').trim();
          if (rawSvg) blocks.push(`\`\`\`svg\n${rawSvg}\n\`\`\``);
          continue;
        }
        const key = el.getAttribute('data-img-key') || '';
        const w = el.getAttribute('data-width') || '85';
        const a = el.getAttribute('data-align') || 'center';
        const cap = (el.querySelector('figcaption')?.textContent || 'Figure').replace(/\|/g, ' ').trim();
        const url = key.startsWith('http') || key.startsWith('data:') ? key : `makaw-img://${key}`;
        blocks.push(`![${cap}|width=${w}%|align=${a}](${url})`);
        continue;
      }
      if (tag === 'table') {
        const rows = [];
        const trs = el.querySelectorAll('tr');
        trs.forEach((tr, rIdx) => {
          const cells = [];
          tr.querySelectorAll('th,td').forEach(td => cells.push(inlineDomToMarkup(td).replace(/\|/g, '\\|').trim()));
          if (cells.length > 0) {
            rows.push(`| ${cells.join(' | ')} |`);
            if (rIdx === 0) rows.push(`| ${cells.map(() => '---').join(' | ')} |`);
          }
        });
        if (rows.length > 0) blocks.push(rows.join('\n'));
        continue;
      }
      if (tag === 'blockquote') {
        const txt = inlineDomToMarkup(el).trim();
        if (txt) blocks.push(`> ${txt}`);
        continue;
      }
      if (tag === 'ul') {
        const items = [];
        el.querySelectorAll('li').forEach(li => {
          if (li.classList.contains('makaw-task')) {
            const chk = li.getAttribute('data-checked') === 'true' ? 'x' : ' ';
            const raw = inlineDomToMarkup(li).replace(/^[☑☐]\s*/, '').trim();
            items.push(`- [${chk}] ${raw}`);
          } else {
            items.push(`- ${inlineDomToMarkup(li).trim()}`);
          }
        });
        if (items.length > 0) blocks.push(items.join('\n'));
        continue;
      }
      if (tag === 'ol') {
        const items = [];
        el.querySelectorAll('li').forEach((li, idx) => items.push(`${idx + 1}. ${inlineDomToMarkup(li).trim()}`));
        if (items.length > 0) blocks.push(items.join('\n'));
        continue;
      }

      const align = (el.getAttribute('data-align') || el.style?.textAlign || '').toLowerCase();
      const alignLine = (align && align !== 'left' && align !== 'start') ? `<!-- align:${align} -->\n` : '';
      const noIndentLine = el.classList.contains('makaw-no-indent') && align !== 'center' ? '<!-- no-indent -->\n' : '';
      const txt = inlineDomToMarkup(el).trim();
      if (!txt) continue;
      if (tag === 'h1') blocks.push(`${alignLine}# ${txt}`);
      else if (tag === 'h2') blocks.push(`${alignLine}## ${txt}`);
      else if (tag === 'h3') blocks.push(`${alignLine}### ${txt}`);
      else if (tag === 'h4') blocks.push(`${alignLine}#### ${txt}`);
      else blocks.push(`${noIndentLine}${alignLine}${txt}`);
    }
    let result = blocks.join('\n\n');
    if (currentFootnoteDefs) result = result ? `${result}\n\n${currentFootnoteDefs}` : currentFootnoteDefs;
    if (currentBibComment) result = result ? `${result}\n\n${currentBibComment}` : currentBibComment;
    return result;
  }

  function emitNow() {
    if (isApplyingHost) return;
    clearTimeout(changeTimer);
    const markup = domToMarkup();
    const plain = (docBody.innerText || '').trim();
    const words = plain ? plain.split(/\s+/).length : 0;
    const pages = Math.max(1, Math.ceil(docBody.scrollHeight / 920));
    const mathCount = docBody.querySelectorAll('.makaw-math-block, .makaw-math-inline').length;
    const footnoteCount = docBody.querySelectorAll('.makaw-fn-ref').length;
    post({ type: 'contentChanged', markup, words, chars: plain.length, pages, mathCount, footnoteCount });
  }

  function normalizeEditedDom() {
    docBody.querySelectorAll('span, font').forEach((node) => {
      if (node.closest('.makaw-math-block, .makaw-math-inline, .makaw-code, .makaw-svg-figure, .makaw-pagebreak')) return;
      if (node.style) {
        node.style.fontFamily = '';
        node.style.fontSize = '';
        node.style.lineHeight = '';
        node.style.letterSpacing = '';
        const c = (node.style.color || '').replace(/\s+/g, '').toLowerCase();
        if (c === '#111827' || c === 'rgb(17,24,39)' || c === 'rgb(15,23,42)' || c === 'rgb(30,41,59)' || c === 'rgb(0,0,0)') {
          node.style.color = '';
        }
        const bg = (node.style.backgroundColor || '').replace(/\s+/g, '').toLowerCase();
        if (bg === 'transparent' || bg === 'rgba(0,0,0,0)' || bg === 'rgb(255,255,255)') {
          node.style.backgroundColor = '';
        }
        if (!node.getAttribute('style') || !node.getAttribute('style').trim()) node.removeAttribute('style');
      }
      if (node.tagName === 'FONT') {
        node.removeAttribute('face');
        node.removeAttribute('size');
        node.removeAttribute('color');
      }
    });
  }

  function scheduleEmitChange() {
    if (isApplyingHost) return;
    normalizeEditedDom();
    clearTimeout(changeTimer);
    changeTimer = setTimeout(emitNow, 120);
  }

  docBody.addEventListener('input', scheduleEmitChange);

  let lastSelText = '';
  let selTimer = null;
  document.addEventListener('selectionchange', () => {
    clearTimeout(selTimer);
    selTimer = setTimeout(() => {
      const sel = window.getSelection();
      let txt = '';
      if (sel && !sel.isCollapsed && sel.rangeCount > 0 && docBody.contains(sel.anchorNode)) {
        txt = sel.toString().trim();
      }
      if (txt !== lastSelText) {
        lastSelText = txt;
        post({ type: 'selectionChanged', text: txt });
      }
    }, 80);
  });

  function mergeFootnoteDefs(prevDefs, addedDefs) {
    const map = new Map();
    for (const src of [prevDefs || '', addedDefs || '']) {
      for (const ln of src.split('\n')) {
        const m = ln.trim().match(/^\[\^(\d+)\]:\s*(.+)$/);
        if (m) map.set(m[1], m[2].trim());
      }
    }
    const items = [];
    map.forEach((text, id) => items.push({ id, text }));
    return {
      list: items,
      defsText: items.map(f => `[^${f.id}]: ${f.text}`).join('\n')
    };
  }

  function insertMarkupFragment(rawMarkup, replaceSelection) {
    docBody.focus();
    const prevFn = currentFootnoteDefs;
    const prevBib = currentBibComment;
    const html = markupToHtml(rawMarkup || '');
    const mergedFn = mergeFootnoteDefs(prevFn, currentFootnoteDefs);
    currentFootnoteDefs = mergedFn.defsText;
    currentBibComment = currentBibComment || prevBib;

    const tmp = document.createElement('div');
    tmp.innerHTML = html;
    const nodes = [...tmp.childNodes].filter(n => !(n.nodeType === 1 && n.tagName === 'P' && !n.textContent.trim() && n.querySelectorAll('br').length === 1 && tmp.childNodes.length > 1));
    if (nodes.length === 0) return;

    const sel = window.getSelection();
    let hostBlock = null;
    let replaceWholeHost = false;
    if (sel && sel.rangeCount > 0 && docBody.contains(sel.anchorNode)) {
      let cur = sel.anchorNode;
      while (cur && cur !== docBody && cur.parentNode !== docBody) cur = cur.parentNode;
      if (cur && cur.parentNode === docBody) hostBlock = cur;
      if (replaceSelection && !sel.isCollapsed) {
        const selectedStr = sel.toString().trim();
        const hostStr = hostBlock ? (hostBlock.textContent || '').trim() : '';
        if (hostBlock && selectedStr && selectedStr === hostStr) {
          replaceWholeHost = true;
        } else {
          const rng = sel.getRangeAt(0);
          rng.deleteContents();
          if (hostBlock && !(hostBlock.textContent || '').trim()) replaceWholeHost = true;
        }
      }
    }

    let anchorNext = null;
    if (replaceWholeHost && hostBlock) {
      anchorNext = hostBlock.nextSibling;
      hostBlock.remove();
    } else if (hostBlock) {
      if (!(hostBlock.textContent || '').trim() && hostBlock.tagName === 'P') {
        anchorNext = hostBlock.nextSibling;
        hostBlock.remove();
      } else {
        anchorNext = hostBlock.nextSibling;
      }
    }

    let lastInserted = null;
    for (const node of nodes) {
      if (anchorNext) docBody.insertBefore(node, anchorNext);
      else docBody.appendChild(node);
      lastInserted = node;
    }

    hydrateMathAndFootnotes(mergedFn.list);
    if (sel && lastInserted) {
      try {
        const r = document.createRange();
        r.selectNodeContents(lastInserted);
        r.collapse(false);
        sel.removeAllRanges();
        sel.addRange(r);
      } catch (_) {}
    }
    emitNow();
  }
  headerEl.addEventListener('input', () => {
    currentLayout.headerText = headerEl.textContent || '';
    post({ type: 'headerFooterChanged', headerText: currentLayout.headerText, footerText: currentLayout.footerText });
  });
  footerEl.addEventListener('input', () => {
    currentLayout.footerText = footerEl.textContent || '';
    post({ type: 'headerFooterChanged', headerText: currentLayout.headerText, footerText: currentLayout.footerText });
  });

  // Header/footer double-click-to-edit state machine: locked by default,
  // double-click enters edit mode, blur/Enter/Escape exits back to locked.
  function setHfEditable(el, on) {
    el.contentEditable = on ? 'true' : 'false';
    el.classList.toggle('hf-editing', on);
    el.spellcheck = on;
  }
  function exitHfEdit(el) {
    if (!el) return;
    const txt = (el.textContent || '').replace(/\s+/g, ' ').trim();
    el.textContent = txt;
    if (el === headerEl) currentLayout.headerText = txt;
    else currentLayout.footerText = txt;
    setHfEditable(el, false);
    if (hfEditingEl === el) hfEditingEl = null;
    post({ type: 'headerFooterChanged', headerText: currentLayout.headerText, footerText: currentLayout.footerText });
  }
  function enterHfEdit(el, ev) {
    if (docReadOnly) return;
    if (hfEditingEl && hfEditingEl !== el) exitHfEdit(hfEditingEl);
    hfEditingEl = el;
    setHfEditable(el, true);
    el.focus();
    try {
      const range = ev && document.caretRangeFromPoint ? document.caretRangeFromPoint(ev.clientX, ev.clientY) : null;
      const sel = window.getSelection();
      if (range && el.contains(range.startContainer)) {
        sel.removeAllRanges();
        sel.addRange(range);
      } else {
        const r = document.createRange();
        r.selectNodeContents(el);
        r.collapse(false);
        sel.removeAllRanges();
        sel.addRange(r);
      }
    } catch (e) { /* caret placement is best-effort */ }
  }
  const headerBand = document.getElementById('page-header-band');
  const footerBand = document.getElementById('page-footer-band');
  if (headerBand) headerBand.addEventListener('dblclick', (ev) => enterHfEdit(headerEl, ev));
  if (footerBand) footerBand.addEventListener('dblclick', (ev) => enterHfEdit(footerEl, ev));
  [headerEl, footerEl].forEach((el) => {
    setHfEditable(el, false);
    el.addEventListener('focusout', (ev) => {
      if (ev.relatedTarget && el.contains(ev.relatedTarget)) return;
      if (hfEditingEl === el) exitHfEdit(el);
    });
    el.addEventListener('keydown', (ev) => {
      if (ev.key === 'Enter' || ev.key === 'Escape') {
        ev.preventDefault();
        exitHfEdit(el);
        docBody.focus();
      }
    });
    el.addEventListener('paste', (ev) => {
      ev.preventDefault();
      const text = (ev.clipboardData && ev.clipboardData.getData('text/plain')) || '';
      document.execCommand('insertText', false, text.replace(/\s+/g, ' '));
    });
  });

  docBody.addEventListener('paste', (ev) => {
    const items = ev.clipboardData?.items;
    if (items) {
      for (const it of items) {
        if (it.type && it.type.startsWith('image/')) {
          ev.preventDefault();
          const blob = it.getAsFile();
          if (!blob) return;
          const reader = new FileReader();
          reader.onload = () => {
            post({ type: 'pastedImage', dataUrl: reader.result, mimeType: it.type });
          };
          reader.readAsDataURL(blob);
          return;
        }
      }
    }
    const plain = ev.clipboardData ? ev.clipboardData.getData('text/plain') : '';
    if (plain) {
      ev.preventDefault();
      document.execCommand('insertText', false, plain);
    }
  });

  document.addEventListener('keydown', (e) => {
    if (e.ctrlKey && !e.altKey) {
      const k = e.key.toLowerCase();
      if (k === 's' && e.shiftKey) { e.preventDefault(); post({ type: 'command', name: 'DocsSaveAs' }); }
      else if (k === 's') { e.preventDefault(); post({ type: 'command', name: 'DocsSave' }); }
      else if (k === 'p') { e.preventDefault(); post({ type: 'command', name: 'DocsPrint' }); }
      else if (k === 'n') { e.preventDefault(); post({ type: 'command', name: 'DocsNewDoc' }); }
      else if (k === 'w') { e.preventDefault(); post({ type: 'command', name: 'DocsCloseDocument' }); }
      else if (k === 'f') { e.preventDefault(); post({ type: 'command', name: 'DocsFindOpen' }); }
      else if (k === 'h') { e.preventDefault(); post({ type: 'command', name: 'DocsFindOpen' }); }
      else if (k === 'j') { e.preventDefault(); post({ type: 'command', name: 'DocAiTransform' }); }
    }
  });

  function execRichCommand(cmd, value) {
    docBody.focus();
    if (cmd === 'formatBlock') {
      document.execCommand('formatBlock', false, value);
    } else if (cmd === 'align') {
      const map = { left: 'justifyLeft', center: 'justifyCenter', right: 'justifyRight', justify: 'justifyFull' };
      document.execCommand(map[value] || 'justifyLeft', false, null);
      const sel = window.getSelection();
      if (sel && sel.rangeCount > 0 && docBody.contains(sel.anchorNode)) {
        let cur = sel.anchorNode.nodeType === 1 ? sel.anchorNode : sel.anchorNode.parentNode;
        while (cur && cur !== docBody && cur.parentNode !== docBody) cur = cur.parentNode;
        if (cur && cur.parentNode === docBody) {
          if (value && value !== 'left') cur.setAttribute('data-align', value);
          else cur.removeAttribute('data-align');
        }
      }
    } else if (cmd === 'clearFormat') {
      document.execCommand('removeFormat', false, null);
    } else if (cmd === 'insertCode') {
      const lang = (value && value.lang) || 'csharp';
      const code = (value && value.code) || '// code';
      const pre = document.createElement('pre');
      pre.className = 'makaw-code';
      pre.setAttribute('data-lang', lang);
      pre.textContent = code;
      const pAfter = document.createElement('p');
      pAfter.innerHTML = '<br>';
      insertBlockAtSelection(pre, pAfter);
    } else if (cmd === 'insertImage') {
      const { key, dataUrl, caption, widthPercent, align } = value;
      imageMap[key] = dataUrl;
      const fig = document.createElement('figure');
      fig.className = 'makaw-figure';
      fig.setAttribute('contenteditable', 'false');
      fig.setAttribute('data-img-key', key);
      fig.setAttribute('data-width', String(widthPercent || 80));
      fig.setAttribute('data-align', align || 'center');
      const img = document.createElement('img');
      img.src = dataUrl;
      img.style.width = `${widthPercent || 80}%`;
      img.alt = caption || 'Figure';
      const cap = document.createElement('figcaption');
      cap.textContent = caption || 'Figure 1';
      fig.appendChild(img);
      fig.appendChild(cap);
      const pAfter = document.createElement('p');
      pAfter.innerHTML = '<br>';
      insertBlockAtSelection(fig, pAfter);
    } else if (cmd === 'insertTable') {
      const rows = (value && value.rows) || 3;
      const cols = (value && value.cols) || 3;
      const tbl = document.createElement('table');
      const thead = document.createElement('thead');
      const hr = document.createElement('tr');
      for (let c = 0; c < cols; c++) { const th = document.createElement('th'); th.textContent = `Column ${c + 1}`; hr.appendChild(th); }
      thead.appendChild(hr);
      tbl.appendChild(thead);
      const tbody = document.createElement('tbody');
      for (let r = 1; r < rows; r++) {
        const tr = document.createElement('tr');
        for (let c = 0; c < cols; c++) { const td = document.createElement('td'); td.textContent = 'Value'; tr.appendChild(td); }
        tbody.appendChild(tr);
      }
      tbl.appendChild(tbody);
      insertBlockAtSelection(tbl, document.createElement('p'));
    } else if (cmd === 'tableAddRow' || cmd === 'tableAddCol' || cmd === 'tableDeleteRow' || cmd === 'tableDeleteCol') {
      // Operate on the table containing the caret (fall back to the last
      // table) instead of always the document's last table.
      const selNow = window.getSelection();
      let tbl = null;
      let anchorCell = null;
      if (selNow && selNow.anchorNode) {
        let n = selNow.anchorNode.nodeType === 1 ? selNow.anchorNode : selNow.anchorNode.parentNode;
        while (n && n !== docBody) {
          if (n.tagName === 'TABLE') { tbl = n; break; }
          if (!anchorCell && (n.tagName === 'TD' || n.tagName === 'TH')) anchorCell = n;
          n = n.parentNode;
        }
      }
      if (!tbl) tbl = docBody.querySelector('table:last-of-type');
      if (tbl) {
        if (cmd === 'tableAddRow') {
          const tbody = tbl.querySelector('tbody') || tbl;
          const cols = Math.max(1, tbl.querySelector('tr')?.children.length || 3);
          const tr = document.createElement('tr');
          for (let c = 0; c < cols; c++) { const td = document.createElement('td'); td.textContent = 'Cell'; tr.appendChild(td); }
          tbody.appendChild(tr);
        } else if (cmd === 'tableAddCol') {
          tbl.querySelectorAll('tr').forEach((tr, idx) => {
            const cell = document.createElement(idx === 0 ? 'th' : 'td');
            cell.textContent = idx === 0 ? 'Column' : 'Cell';
            tr.appendChild(cell);
          });
        } else if (cmd === 'tableDeleteRow') {
          const row = anchorCell ? anchorCell.closest('tr') : null;
          if (row && tbl.querySelectorAll('tr').length > 1) row.remove();
        } else if (cmd === 'tableDeleteCol') {
          if (anchorCell) {
            const row = anchorCell.closest('tr');
            const colIdx = row ? Array.prototype.indexOf.call(row.children, anchorCell) : -1;
            const colCount = tbl.querySelector('tr')?.children.length || 0;
            if (colIdx >= 0 && colCount > 1) {
              tbl.querySelectorAll('tr').forEach((tr) => { if (tr.children[colIdx]) tr.children[colIdx].remove(); });
            }
          }
        }
      }
    } else if (cmd === 'insertHyperlink') {
      const url = value && value.url ? String(value.url) : '';
      const label = value && value.text ? String(value.text) : url;
      if (url) {
        const sel = window.getSelection();
        if (sel && !sel.isCollapsed && sel.rangeCount > 0 && docBody.contains(sel.anchorNode)) {
          document.execCommand('createLink', false, url);
        } else {
          const a = document.createElement('a');
          a.href = url;
          a.textContent = label;
          if (sel && sel.rangeCount > 0 && docBody.contains(sel.anchorNode)) {
            const range = sel.getRangeAt(0);
            range.insertNode(a);
            const after = document.createTextNode(' ');
            a.after(after);
            range.setStartAfter(after);
            range.collapse(true);
            sel.removeAllRanges();
            sel.addRange(range);
          } else {
            const p = document.createElement('p');
            p.appendChild(a);
            docBody.appendChild(p);
          }
        }
      }
    } else if (cmd === 'insertPageBreak') {
      const div = document.createElement('div');
      div.className = 'makaw-pagebreak';
      div.setAttribute('contenteditable', 'false');
      div.textContent = '— Page Break —';
      insertBlockAtSelection(div, document.createElement('p'));
    } else if (cmd === 'insertHr') {
      insertBlockAtSelection(document.createElement('hr'), document.createElement('p'));
    } else {
      document.execCommand(cmd, false, value ?? null);
    }
    emitNow();
  }

  function insertBlockAtSelection(node, trailing) {
    const sel = window.getSelection();
    let hostBlock = null;
    if (sel && sel.rangeCount > 0 && docBody.contains(sel.anchorNode)) {
      let cur = sel.anchorNode;
      while (cur && cur !== docBody && cur.parentNode !== docBody) {
        cur = cur.parentNode;
      }
      if (cur && cur.parentNode === docBody) hostBlock = cur;
    }

    if (hostBlock) {
      docBody.insertBefore(node, hostBlock.nextSibling);
      docBody.insertBefore(trailing, node.nextSibling);
    } else {
      docBody.appendChild(node);
      docBody.appendChild(trailing);
    }

    if (sel) {
      const rng = document.createRange();
      rng.setStart(trailing, 0);
      rng.collapse(true);
      sel.removeAllRanges();
      sel.addRange(rng);
    }
  }

  if (window.chrome && window.chrome.webview) {
    window.chrome.webview.addEventListener('message', (event) => {
      const msg = event.data;
      if (!msg || !msg.type) return;

      if (msg.type === 'load') {
        isApplyingHost = true;
        imageMap = Object.assign(Object.create(null), msg.images || {});
        if (msg.theme === 'light') document.body.classList.add('theme-light');
        else document.body.classList.remove('theme-light');
        applyLayoutToDom(msg.layout);
        if (typeof msg.zoom === 'number') document.documentElement.style.setProperty('--zoom', String(msg.zoom));
        docBody.innerHTML = markupToHtml(msg.markup || '');
        const fnMatches = [...(msg.markup || '').matchAll(/^\s*\[\^(\d+)\]:\s*(.+)$/gm)]
          .map(m => ({ id: m[1], text: m[2].trim() }));
        hydrateMathAndFootnotes(fnMatches);
        docBody.contentEditable = msg.readOnly ? 'false' : 'true';
        docReadOnly = !!msg.readOnly;
        if (docReadOnly) { exitHfEdit(headerEl); exitHfEdit(footerEl); }
        isApplyingHost = false;
        post({
          type: 'loadedStats',
          mathCount: docBody.querySelectorAll('.makaw-math-block, .makaw-math-inline').length,
          footnoteCount: docBody.querySelectorAll('.makaw-fn-ref').length
        });
      } else if (msg.type === 'applyLayout') {
        applyLayoutToDom(msg.layout);
      } else if (msg.type === 'streamPreview') {
        isApplyingHost = true;
        if (msg.images && typeof msg.images === 'object') imageMap = Object.assign(imageMap, msg.images);
        if (msg.layout) applyLayoutToDom(msg.layout);
        docBody.innerHTML = markupToHtml(msg.markup || '');
        const fnMatches = [...(msg.markup || '').matchAll(/^\s*\[\^(\d+)\]:\s*(.+)$/gm)]
          .map(m => ({ id: m[1], text: m[2].trim() }));
        hydrateMathAndFootnotes(fnMatches);
        docBody.contentEditable = docReadOnly ? 'false' : 'true';
        isApplyingHost = false;
        const scroller = document.scrollingElement || document.documentElement;
        if (scroller) scroller.scrollTop = scroller.scrollHeight;
      } else if (msg.type === 'find') {
        try { window.find(msg.query || '', false, !!msg.backward, true, false, false, false); } catch (e) { /* find unsupported */ }
      } else if (msg.type === 'setZoom') {
        document.documentElement.style.setProperty('--zoom', String(msg.zoom || 1.0));
      } else if (msg.type === 'setTheme') {
        if (msg.theme === 'light') document.body.classList.add('theme-light');
        else document.body.classList.remove('theme-light');
      } else if (msg.type === 'execFormat') {
        execRichCommand(msg.cmd, msg.value);
      } else if (msg.type === 'insertMarkup') {
        insertMarkupFragment(msg.markup || '', !!msg.replaceSelection);
      } else if (msg.type === 'focus') {
        docBody.focus();
      }
    });
  }

  docBody.addEventListener('click', (ev) => {
    const mathEl = ev.target && ev.target.closest ? ev.target.closest('.makaw-math-block, .makaw-math-inline') : null;
    if (mathEl) {
      ev.preventDefault();
      post({
        type: 'editEquation',
        latex: unescapeAttr(mathEl.getAttribute('data-tex') || mathEl.textContent || ''),
        display: mathEl.classList.contains('makaw-math-block')
      });
    }
  });

  post({ type: 'ready' });
})();
