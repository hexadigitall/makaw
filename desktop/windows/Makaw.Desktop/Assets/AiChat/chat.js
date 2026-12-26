(() => {
  const threadEl = document.getElementById('thread');
  const lightbox = document.getElementById('lightbox');
  const lightboxImg = document.getElementById('lightbox-img');
  let currentMessages = [];

  if (lightbox) {
    lightbox.addEventListener('click', () => { lightbox.hidden = true; });
  }

  function post(obj) {
    try {
      if (window.chrome && window.chrome.webview) {
        window.chrome.webview.postMessage(obj);
      }
    } catch (_) {}
  }

  function escapeHtml(s) {
    return String(s ?? '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function sanitizeSvg(svg) {
    return String(svg ?? '')
      .replace(/<script[\s\S]*?<\/script>/gi, '')
      .replace(/\son[a-z]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)/gi, '');
  }

  function renderMathExpr(expr, displayMode) {
    const clean = String(expr ?? '').trim();
    if (!clean) return '';
    try {
      if (window.MakawMath2D && typeof window.MakawMath2D.renderToMathElement === 'function') {
        const el = window.MakawMath2D.renderToMathElement(clean, !!displayMode);
        if (el) {
          const html = el.outerHTML || '';
          if (html) {
            return displayMode
              ? `<div class="math-display" data-math="1">${html}</div>`
              : `<span class="math-inline" data-math="1">${html}</span>`;
          }
        }
      }
    } catch (_) {}
    return displayMode
      ? `<div class="math-display" data-math="1"><code>${escapeHtml(clean)}</code></div>`
      : `<code class="inline" data-math="1">${escapeHtml(clean)}</code>`;
  }

  function highlightCode(code, lang) {
    const text = String(code ?? '');
    const tokens = [];
    const stash = (cls, val) => {
      const idx = tokens.length;
      tokens.push(`<span class="${cls}">${escapeHtml(val)}</span>`);
      return `\u0001T${idx}\u0002`;
    };

    let tmp = text;
    if (/^(py|python|sh|bash|zsh|yaml|yml|ps1|powershell|r)$/i.test(lang)) {
      tmp = tmp.replace(/(#[^\n]*)/g, (_, m) => stash('tok-com', m));
    } else if (/^(sql)$/i.test(lang)) {
      tmp = tmp.replace(/(--[^\n]*)/g, (_, m) => stash('tok-com', m));
    } else if (!/^(txt|text|csv|md|markdown)$/i.test(lang)) {
      tmp = tmp.replace(/(\/\/[^\n]*|\/\*[\s\S]*?\*\/)/g, (_, m) => stash('tok-com', m));
    }

    tmp = tmp.replace(/("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')/g, (_, m) => stash('tok-str', m));
    let out = escapeHtml(tmp);
    out = out.replace(/\b(function|return|const|let|var|class|struct|record|enum|interface|public|private|internal|protected|static|async|await|def|import|from|export|if|else|elif|for|while|switch|case|break|continue|try|catch|finally|throw|new|using|namespace|SELECT|FROM|WHERE|JOIN|INSERT|UPDATE|CREATE|TABLE|GROUP BY|ORDER BY|void|bool|int|string|float|double|true|false|null|None|True|False)\b/g, '<span class="tok-kw">$1</span>');
    out = out.replace(/\b(\d+(?:\.\d+)?)\b/g, '<span class="tok-num">$1</span>');
    return out.replace(/\u0001T(\d+)\u0002/g, (_, idx) => tokens[Number(idx)] || '');
  }

  function formatInline(raw) {
    const placeholders = [];
    const put = (html) => {
      const id = placeholders.length;
      placeholders.push(html);
      return `\u0001P${id}\u0002`;
    };

    let s = String(raw ?? '');
    // Images: ![alt](url)
    s = s.replace(/!\[([^\]]*)\]\(([^)\s]+)\)/g, (_, alt, url) => {
      if (!/^(https?:|data:image\/)/i.test(url)) return escapeHtml(alt);
      return put(`<img class="inline-img" src="${escapeHtml(url)}" alt="${escapeHtml(alt)}" />`);
    });
    // Inline code
    s = s.replace(/`([^`\n]+)`/g, (_, c) => put(`<code class="inline">${escapeHtml(c)}</code>`));
    // Inline math $...$ or \(...\)
    s = s.replace(/\\\(([\s\S]*?)\\\)/g, (_, m) => put(renderMathExpr(m, false)));
    s = s.replace(/\$([^$\n]+)\$/g, (_, m) => put(renderMathExpr(m, false)));
    // Safe links [label](url)
    s = s.replace(/\[([^\]]+)\]\((https?:\/\/[^)\s]+|mailto:[^)\s]+)\)/g, (_, label, url) =>
      put(`<a href="#" data-open-url="${escapeHtml(url)}">${escapeHtml(label)}</a>`));

    s = escapeHtml(s);
    s = s.replace(/&lt;u&gt;([\s\S]*?)&lt;\/u&gt;/gi, '<u>$1</u>');
    s = s.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
    s = s.replace(/~~([^~]+)~~/g, '<del>$1</del>');
    s = s.replace(/\*([^*]+)\*/g, '<em>$1</em>');
    return s.replace(/\u0001P(\d+)\u0002/g, (_, idx) => placeholders[Number(idx)] || '');
  }

  function encodePayload(str) {
    return btoa(unescape(encodeURIComponent(str)));
  }

  function decodePayload(b64) {
    return decodeURIComponent(escape(atob(b64)));
  }

  function renderMarkdown(markdown, msgIdx) {
    const lines = String(markdown ?? '').replace(/\r\n?/g, '\n').split('\n');
    const html = [];
    let i = 0;
    let inUl = false;
    let inOl = false;

    const closeLists = () => {
      if (inUl) { html.push('</ul>'); inUl = false; }
      if (inOl) { html.push('</ol>'); inOl = false; }
    };

    while (i < lines.length) {
      const raw = lines[i];
      const t = raw.trim();

      // Skip hidden layout comments in chat preview
      if (/^<!--[\s\S]*?-->$/.test(t)) {
        if (/pagebreak/i.test(t)) { closeLists(); html.push('<hr />'); }
        i++;
        continue;
      }

      // Fenced code / SVG / HTML block
      if (t.startsWith('```')) {
        closeLists();
        const lang = t.slice(3).trim().toLowerCase();
        i++;
        const buf = [];
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          buf.push(lines[i]);
          i++;
        }
        if (i < lines.length) i++;
        const content = buf.join('\n');

        if (lang === 'svg' && /<svg[\s>]/i.test(content)) {
          const cleanSvg = sanitizeSvg(content);
          const b64 = encodePayload(cleanSvg);
          html.push(`<div class="svg-card" data-svg="1">
            <div class="block-bar">
              <span>SVG Vector Diagram</span>
              <div class="block-actions">
                <button class="mini-btn" data-action="exportSvg" data-msg="${msgIdx}" data-payload="${b64}">Save .svg</button>
                <button class="mini-btn" data-toggle-svg="1">Code</button>
              </div>
            </div>
            <div class="svg-stage">${cleanSvg}</div>
            <pre hidden><code>${highlightCode(cleanSvg, 'xml')}</code></pre>
          </div>`);
          continue;
        }

        const b64Code = encodePayload(content);
        const isHtml = lang === 'html' || lang === 'htm';
        const isShell = ['bash', 'sh', 'shell', 'zsh', 'powershell', 'ps1', 'pwsh', 'cmd', 'bat', 'dos'].includes(lang);
        const previewBtn = isHtml
          ? `<button class="mini-btn" data-toggle-html="1">Preview HTML</button>`
          : '';
        const runShellBtn = isShell
          ? `<button class="mini-btn" data-action="runInTerminal" data-msg="${msgIdx}" data-lang="${escapeHtml(lang || 'bash')}" data-payload="${b64Code}">Run in Shell</button>`
          : '';
        const htmlFrame = isHtml
          ? `<iframe class="html-preview-frame" sandbox="allow-same-origin" hidden srcdoc="${escapeHtml(content)}"></iframe>`
          : '';
        html.push(`<div class="code-card" data-code="1">
          <div class="block-bar">
            <span>${escapeHtml(lang || 'code')}</span>
            <div class="block-actions">
              ${previewBtn}
              <button class="mini-btn" data-copy-b64="${b64Code}">Copy</button>
              <button class="mini-btn" data-action="openInAnvil" data-msg="${msgIdx}" data-lang="${escapeHtml(lang || 'txt')}" data-payload="${b64Code}">Open in Anvil</button>
              ${runShellBtn}
              <button class="mini-btn" data-action="saveCode" data-msg="${msgIdx}" data-lang="${escapeHtml(lang || 'txt')}" data-payload="${b64Code}">Save File</button>
            </div>
          </div>
          <pre><code>${highlightCode(content, lang)}</code></pre>
          ${htmlFrame}
        </div>`);
        continue;
      }

      // Standalone <svg>...</svg> block
      if (/^<svg[\s>]/i.test(t)) {
        closeLists();
        const svgBuf = [raw];
        while (!/<\/svg>/i.test(lines[i]) && i + 1 < lines.length) {
          i++;
          svgBuf.push(lines[i]);
        }
        i++;
        const cleanSvg = sanitizeSvg(svgBuf.join('\n'));
        const b64 = encodePayload(cleanSvg);
        html.push(`<div class="svg-card" data-svg="1">
          <div class="block-bar">
            <span>SVG Vector Diagram</span>
            <div class="block-actions">
              <button class="mini-btn" data-action="exportSvg" data-msg="${msgIdx}" data-payload="${b64}">Save .svg</button>
            </div>
          </div>
          <div class="svg-stage">${cleanSvg}</div>
        </div>`);
        continue;
      }

      // Multi-line display math $$...$$ or \[...\]
      if (t.startsWith('$$') || t.startsWith('\\[')) {
        closeLists();
        const isBracket = t.startsWith('\\[');
        const closeTok = isBracket ? '\\]' : '$$';
        const firstInner = t.slice(2);
        if (firstInner.includes(closeTok)) {
          const endIdx = firstInner.indexOf(closeTok);
          html.push(renderMathExpr(firstInner.slice(0, endIdx), true));
          i++;
          continue;
        }
        const mBuf = [firstInner];
        i++;
        while (i < lines.length && !lines[i].includes(closeTok)) {
          mBuf.push(lines[i]);
          i++;
        }
        if (i < lines.length) {
          const last = lines[i];
          mBuf.push(last.slice(0, last.indexOf(closeTok)));
          i++;
        }
        html.push(renderMathExpr(mBuf.join('\n'), true));
        continue;
      }

      // GFM Pipe Table
      if (t.startsWith('|') && t.endsWith('|') && t.length > 2) {
        closeLists();
        const tableRows = [];
        while (i < lines.length) {
          const lt = lines[i].trim();
          if (!lt.startsWith('|') || !lt.endsWith('|')) break;
          i++;
          if (/^\|[\s:\-\|]+\|$/.test(lt)) continue;
          tableRows.push(lt.slice(1, -1).split('|').map(c => c.trim()));
        }
        if (tableRows.length > 0) {
          const csv = tableRows.map(r => r.map(c => `"${c.replace(/"/g, '""')}"`).join(',')).join('\n');
          const b64Csv = encodePayload(csv);
          const mdTbl = tableRows.map((r, ri) => {
            const line = `| ${r.join(' | ')} |`;
            if (ri === 0) return `${line}\n| ${r.map(() => '---').join(' | ')} |`;
            return line;
          }).join('\n');
          const b64TblMd = encodePayload(mdTbl);

          let tblHtml = `<div class="table-card" data-table="1">
            <div class="block-bar">
              <span>Table (${tableRows.length} rows)</span>
              <div class="block-actions">
                <button class="mini-btn" data-copy-b64="${b64Csv}">Copy CSV</button>
                <button class="mini-btn" data-action="insertSheets" data-msg="${msgIdx}" data-payload="${b64TblMd}">Into Sheet</button>
                <button class="mini-btn" data-action="exportXlsx" data-msg="${msgIdx}" data-payload="${b64TblMd}">Export .xlsx</button>
              </div>
            </div>
            <div class="table-scroll"><table><thead><tr>`;
          for (const h of tableRows[0]) tblHtml += `<th>${formatInline(h)}</th>`;
          tblHtml += `</tr></thead><tbody>`;
          for (let r = 1; r < tableRows.length; r++) {
            tblHtml += '<tr>';
            for (const c of tableRows[r]) tblHtml += `<td>${formatInline(c)}</td>`;
            tblHtml += '</tr>';
          }
          tblHtml += `</tbody></table></div></div>`;
          html.push(tblHtml);
        }
        continue;
      }

      if (t.length === 0) { closeLists(); i++; continue; }
      if (/^([-*_])\1{2,}$/.test(t)) { closeLists(); html.push('<hr />'); i++; continue; }

      const hm = t.match(/^(#{1,4})\s+(.+)$/);
      if (hm) {
        closeLists();
        const lvl = hm[1].length;
        html.push(`<h${lvl}>${formatInline(hm[2])}</h${lvl}>`);
        i++;
        continue;
      }

      if (t.startsWith('> ')) {
        closeLists();
        html.push(`<blockquote>${formatInline(t.slice(2))}</blockquote>`);
        i++;
        continue;
      }

      if (/^[-*+]\s+/.test(t)) {
        if (inOl) { html.push('</ol>'); inOl = false; }
        if (!inUl) { html.push('<ul>'); inUl = true; }
        let li = t.replace(/^[-*+]\s+/, '');
        li = li.replace(/^\[([ xX])\]\s*/, (_, chk) => (chk.toLowerCase() === 'x' ? '☑ ' : '☐ '));
        html.push(`<li>${formatInline(li)}</li>`);
        i++;
        continue;
      }

      if (/^\d+[.)]\s+/.test(t)) {
        if (inUl) { html.push('</ul>'); inUl = false; }
        if (!inOl) { html.push('<ol>'); inOl = true; }
        html.push(`<li>${formatInline(t.replace(/^\d+[.)]\s+/, ''))}</li>`);
        i++;
        continue;
      }

      closeLists();
      html.push(`<p>${formatInline(t)}</p>`);
      i++;
    }
    closeLists();
    return html.join('\n');
  }

  function classifyMessage(body) {
    const raw = String(body ?? '');
    const codeMatch = raw.match(/```([A-Za-z0-9_+#.-]*)[ \t]*\r?\n/);
    const lang = codeMatch ? (codeMatch[1] || '').trim().toLowerCase() : '';
    const isShell = ['bash', 'sh', 'shell', 'zsh', 'powershell', 'ps1', 'pwsh', 'cmd', 'bat'].includes(lang);
    const isLatex = lang === 'latex' || lang === 'tex' || /\\documentclass/.test(raw);
    const hasSvg = lang === 'svg' || /<svg[\s>]/i.test(raw);
    const hasTable = (raw.match(/^\|.+\|\s*$/gm) || []).length >= 2 || /=SUM\(|=AVERAGE\(|=IF\(/i.test(raw);
    const hasSlides = (raw.match(/^\s*(?:#{1,3}\s*)?slide\s+\d+\b/gim) || []).length >= 2 ||
      (/speaker notes/i.test(raw) && (raw.match(/^---\s*$/gm) || []).length >= 2);
    const hasMath = isLatex || /\$\$[\s\S]+?\$\$|\\begin\{(?:equation|align|matrix|bmatrix|theorem|proof)\}/.test(raw);
    const hasCode = !!codeMatch && !hasSvg && !isLatex;
    return { lang, isShell, isLatex, hasSvg, hasTable, hasSlides, hasMath, hasCode };
  }

  function buildWelcomeCardHtml() {
    const starters = [
      {
        mode: 'Academic',
        tag: 'Docs Pro · Academic',
        title: 'Write APA 7th Paper',
        desc: 'Draft formatted papers with citations, references & cover layouts',
        prompt: 'Write a structured academic paper with APA 7th in-text citations and a References section on: ',
      },
      {
        mode: 'Data',
        tag: 'Makaw Sheets · Analytics',
        title: 'Build Formula Model',
        desc: 'Generate tables with live =SUM / =AVERAGE / =IF spreadsheets',
        prompt: 'Build a multi-column financial/analytics Markdown table with Excel formulas (=SUM, =AVERAGE, =IF) for: ',
      },
      {
        mode: 'Code',
        tag: 'Anvil IDE & Shell',
        title: 'Engineer Code & Tests',
        desc: 'Clean code blocks, unit tests, and 1-click Run in Shell',
        prompt: 'Write clean, modular code with error handling and unit tests for: ',
      },
      {
        mode: 'Slides',
        tag: 'Makaw Slides · Decks',
        title: 'Design Presentation',
        desc: 'Multi-slide narrative deck with Speaker Notes & visual cues',
        prompt: 'Create a 6-slide presentation deck with Slide 1..6 headings, concise bullets, and Speaker Notes on: ',
      },
    ];
    let cards = '';
    for (const s of starters) {
      const b64 = encodePayload(s.prompt);
      cards += `<button class="starter-card" data-starter-mode="${escapeHtml(s.mode)}" data-starter-prompt="${b64}">
        <span class="starter-tag">${escapeHtml(s.tag)}</span>
        <span class="starter-title">${escapeHtml(s.title)}</span>
        <span class="starter-desc">${escapeHtml(s.desc)}</span>
      </button>`;
    }
    return `<article class="msg-card welcome-hero" data-msg-idx="0">
      <h2 class="welcome-title">Makaw AI Studio</h2>
      <p class="welcome-sub">Attach files, links, repos, or photos below — outputs adapt cleanly to Docs Pro, Sheets, Slides, LaTeX, and Anvil IDE.</p>
      <div class="starter-grid">${cards}</div>
    </article>`;
  }

  function buildCardHtml(m, idx) {
    if (m.isWelcome) {
      return buildWelcomeCardHtml();
    }
    const isUser = !!m.isUser;
    let attachHtml = '';
    if (Array.isArray(m.attachments) && m.attachments.length > 0) {
      attachHtml = '<div class="attach-row">';
      for (const a of m.attachments) {
        const thumb = a.imageDataUri
          ? `<img class="attach-thumb" src="${escapeHtml(a.imageDataUri)}" alt="${escapeHtml(a.label)}" />`
          : '';
        attachHtml += `<span class="attach-chip">${thumb}<strong>${escapeHtml((a.kind || 'file').toUpperCase())}</strong> ${escapeHtml(a.label)}</span>`;
      }
      attachHtml += '</div>';
    }

    const b64Msg = encodePayload(m.body || '');
    let actionsHtml = '';
    if (!isUser && (m.body || '').length > 10 && m.role === 'Makaw AI') {
      const cls = classifyMessage(m.body);
      const primaries = [];
      if (cls.hasCode || cls.isShell) {
        primaries.push(`<button class="mini-btn primary" data-action="openInAnvil" data-msg="${idx}">Open in Anvil</button>`);
        if (cls.isShell) primaries.push(`<button class="mini-btn" data-action="runInTerminal" data-msg="${idx}" data-lang="${escapeHtml(cls.lang || 'bash')}">Run in Shell</button>`);
        primaries.push(`<button class="mini-btn" data-action="openInDocs" data-msg="${idx}">Docs Pro</button>`);
      } else if (cls.hasTable) {
        primaries.push(`<button class="mini-btn primary" data-action="openInSheets" data-msg="${idx}">Open in Sheets</button>`);
        primaries.push(`<button class="mini-btn" data-action="exportXlsx" data-msg="${idx}">Export .xlsx</button>`);
        primaries.push(`<button class="mini-btn" data-action="openInDocs" data-msg="${idx}">Docs Pro</button>`);
      } else if (cls.hasSlides) {
        primaries.push(`<button class="mini-btn primary" data-action="openInSlides" data-msg="${idx}">Open in Slides</button>`);
        primaries.push(`<button class="mini-btn" data-action="exportPptx" data-msg="${idx}">Export .pptx</button>`);
        primaries.push(`<button class="mini-btn" data-action="openInDocs" data-msg="${idx}">Docs Pro</button>`);
      } else if (cls.hasMath) {
        primaries.push(`<button class="mini-btn primary" data-action="openInLatex" data-msg="${idx}">Open in TeX</button>`);
        primaries.push(`<button class="mini-btn" data-action="exportTex" data-msg="${idx}">Export .tex</button>`);
        primaries.push(`<button class="mini-btn" data-action="openInDocs" data-msg="${idx}">Docs Pro</button>`);
      } else {
        primaries.push(`<button class="mini-btn primary" data-action="openInDocs" data-msg="${idx}">Open in Docs Pro</button>`);
        primaries.push(`<button class="mini-btn" data-action="exportDocx" data-msg="${idx}">DOCX</button>`);
        primaries.push(`<button class="mini-btn" data-action="exportPdf" data-msg="${idx}">PDF</button>`);
      }

      actionsHtml = `<div class="msg-actions">
        ${primaries.join('')}
        <button class="mini-btn" data-copy-b64="${b64Msg}">Copy</button>
        <button class="mini-btn" data-action="regenerate" data-msg="${idx}">Regenerate</button>
        <details class="msg-more">
          <summary class="mini-btn">More ▾</summary>
          <div class="more-menu">
            <span class="more-cat">Workspaces</span>
            <button class="more-item" data-action="openInDocs" data-msg="${idx}">Docs Pro</button>
            <button class="more-item" data-action="openInSheets" data-msg="${idx}">Makaw Sheets</button>
            <button class="more-item" data-action="openInSlides" data-msg="${idx}">Makaw Slides</button>
            <button class="more-item" data-action="openInLatex" data-msg="${idx}">LaTeX Workbench</button>
            <button class="more-item" data-action="openInAnvil" data-msg="${idx}">Anvil IDE</button>
            <span class="more-cat">Export Format</span>
            <button class="more-item" data-action="exportDocx" data-msg="${idx}">Word (.docx)</button>
            <button class="more-item" data-action="exportPdf" data-msg="${idx}">PDF (.pdf)</button>
            <button class="more-item" data-action="exportHtml" data-msg="${idx}">HTML (.html)</button>
            <button class="more-item" data-action="exportXlsx" data-msg="${idx}">Excel (.xlsx)</button>
            <button class="more-item" data-action="exportPptx" data-msg="${idx}">PowerPoint (.pptx)</button>
            <button class="more-item" data-action="exportTex" data-msg="${idx}">LaTeX (.tex)</button>
            <button class="more-item" data-action="exportMd" data-msg="${idx}">Markdown (.md)</button>
          </div>
        </details>
      </div>`;
    } else if (isUser) {
      actionsHtml = `<div class="msg-actions"><button class="mini-btn" data-action="editPrompt" data-msg="${idx}">Edit &amp; Reuse</button></div>`;
    }

    return `<article class="msg-card ${isUser ? 'is-user' : 'is-ai'}" data-msg-idx="${idx}">
      <div class="msg-header">
        <span class="msg-role">${escapeHtml(m.role || 'Makaw AI')}</span>
        <span class="msg-time">${escapeHtml(m.timestamp || '')}</span>
      </div>
      ${attachHtml}
      <div class="msg-body">${renderMarkdown(m.body || '', idx)}</div>
      ${actionsHtml}
    </article>`;
  }

  function postStats() {
    post({
      type: 'stats',
      msgs: threadEl.querySelectorAll('.msg-card').length,
      tables: threadEl.querySelectorAll('[data-table]').length,
      code: threadEl.querySelectorAll('[data-code]').length,
      math: threadEl.querySelectorAll('[data-math]').length,
      svgs: threadEl.querySelectorAll('[data-svg]').length,
      width: document.documentElement.clientWidth || window.innerWidth || 0,
    });
  }

  function renderAll(messages) {
    currentMessages = Array.isArray(messages) ? messages : [];
    threadEl.innerHTML = currentMessages.map((m, idx) => buildCardHtml(m, idx)).join('\n');
    window.scrollTo(0, document.body.scrollHeight);
    postStats();
  }

  threadEl.addEventListener('click', (ev) => {
    const target = ev.target;
    if (!(target instanceof HTMLElement)) return;

    const img = target.closest('img.inline-img, img.attach-thumb');
    if (img instanceof HTMLImageElement && lightbox && lightboxImg) {
      lightboxImg.src = img.src;
      lightbox.hidden = false;
      return;
    }

    const link = target.closest('a[data-open-url]');
    if (link) {
      ev.preventDefault();
      post({ type: 'openLink', url: link.getAttribute('data-open-url') || '' });
      return;
    }

    const copyBtn = target.closest('button[data-copy-b64]');
    if (copyBtn) {
      const txt = decodePayload(copyBtn.getAttribute('data-copy-b64') || '');
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(txt).catch(() => {});
      }
      const old = copyBtn.textContent;
      copyBtn.textContent = 'Copied';
      setTimeout(() => { copyBtn.textContent = old; }, 1200);
      return;
    }

    const toggleSvg = target.closest('button[data-toggle-svg]');
    if (toggleSvg) {
      const card = toggleSvg.closest('.svg-card');
      if (card) {
        const stage = card.querySelector('.svg-stage');
        const pre = card.querySelector('pre');
        const showCode = pre && pre.hidden;
        if (stage) stage.hidden = !!showCode;
        if (pre) pre.hidden = !showCode;
        toggleSvg.textContent = showCode ? 'Diagram' : 'Code';
      }
      return;
    }

    const toggleHtml = target.closest('button[data-toggle-html]');
    if (toggleHtml) {
      const card = toggleHtml.closest('.code-card');
      if (card) {
        const frame = card.querySelector('iframe.html-preview-frame');
        const pre = card.querySelector('pre');
        const showFrame = frame && frame.hidden;
        if (frame) frame.hidden = !showFrame;
        if (pre) pre.hidden = !!showFrame;
        toggleHtml.textContent = showFrame ? 'Code' : 'Preview HTML';
      }
      return;
    }

    const starterBtn = target.closest('button.starter-card[data-starter-prompt]');
    if (starterBtn) {
      const b64p = starterBtn.getAttribute('data-starter-prompt') || '';
      const mode = starterBtn.getAttribute('data-starter-mode') || 'Auto';
      post({ type: 'usePrompt', prompt: decodePayload(b64p), mode, autoSend: false });
      return;
    }

    if (!target.closest('details.msg-more')) {
      for (const d of threadEl.querySelectorAll('details.msg-more[open]')) d.open = false;
    }

    const actBtn = target.closest('button[data-action]');
    if (actBtn) {
      const det = actBtn.closest('details.msg-more');
      if (det) det.open = false;
      const action = actBtn.getAttribute('data-action') || '';
      const msgIdx = Number(actBtn.getAttribute('data-msg') || '-1');
      const payloadB64 = actBtn.getAttribute('data-payload');
      const payload = payloadB64 ? decodePayload(payloadB64) : (currentMessages[msgIdx]?.body || '');
      const lang = actBtn.getAttribute('data-lang') || '';
      post({ type: 'msgAction', action, index: msgIdx, payload, lang });
    }
  });

  if (window.chrome && window.chrome.webview) {
    window.chrome.webview.addEventListener('message', (ev) => {
      const d = ev.data || {};
      if (d.type === 'setTheme') {
        document.body.className = d.theme === 'light' ? 'theme-light' : 'theme-dark';
      } else if (d.type === 'renderThread') {
        renderAll(d.messages);
      } else if (d.type === 'updateMessage') {
        const idx = Number(d.index);
        if (idx >= 0 && idx < currentMessages.length) {
          currentMessages[idx].body = d.body || '';
          const card = threadEl.querySelector(`.msg-card[data-msg-idx="${idx}"] .msg-body`);
          if (card) {
            const nearBottom = (window.innerHeight + window.scrollY) >= (document.body.scrollHeight - 160);
            card.innerHTML = renderMarkdown(d.body || '', idx);
            if (nearBottom) window.scrollTo(0, document.body.scrollHeight);
            postStats();
          }
        }
      }
    });
  }

  window.addEventListener('resize', postStats);
  post({ type: 'ready', width: document.documentElement.clientWidth || window.innerWidth || 0 });
})();
