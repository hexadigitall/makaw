(function () {
  'use strict';
  function post(message) {
    try { window.chrome.webview.postMessage(message); } catch (e) { }
  }
  window.addEventListener('error', function (event) {
    post({ type: 'error', message: String(event.message || 'terminal script error') });
  });
  if (typeof Terminal === 'undefined') {
    post({ type: 'error', message: 'xterm.js did not load.' });
    return;
  }

  var host = document.getElementById('term');
  var terms = Object.create(null);
  var activeId = null;
  var writtenChars = 0;

  function fitNow(entry) {
    if (!entry || !entry.opened || !entry.fit) { return; }
    if (entry.element.clientWidth <= 0 || entry.element.clientHeight <= 0) { return; }
    try { entry.fit.fit(); } catch (e) { }
  }

  function reportSize(id, entry) {
    if (!entry || !entry.opened || !entry.fit) { return; }
    var cols = entry.term.cols;
    var rows = entry.term.rows;
    if (cols === entry.cols && rows === entry.rows) { return; }
    entry.cols = cols;
    entry.rows = rows;
    post({ type: 'resize', id: id, cols: cols, rows: rows });
  }

  function scheduleFit(id) {
    var entry = terms[String(id)];
    if (!entry || !entry.opened) { return; }
    fitNow(entry);
    reportSize(id, entry);
    requestAnimationFrame(function () {
      fitNow(entry);
      reportSize(id, entry);
    });
    setTimeout(function () {
      fitNow(entry);
      reportSize(id, entry);
      if (id === activeId && isNearBottom(entry)) {
        try { entry.term.scrollToBottom(); } catch (e) { }
      }
    }, 80);
  }

  function isNearBottom(entry) {
    try {
      var buf = entry.term.buffer && entry.term.buffer.active;
      if (!buf) { return true; }
      return (buf.baseY - buf.viewportY) <= 2;
    } catch (e) {
      return true;
    }
  }

  function openEntryIfVisible(entry) {
    if (!entry || entry.opened) { return; }
    if (entry.element.style.display === 'none') { return; }
    entry.term.open(entry.element);
    entry.opened = true;
    if (entry.pending.length > 0) {
      var combined = entry.pending.join('');
      entry.pending.length = 0;
      writeToTerm(entry, combined);
    }
    scheduleFit(entry.id);
    if (document.fonts && document.fonts.ready) {
      document.fonts.ready.then(function () {
        if (entry.id === activeId) { scheduleFit(entry.id); }
      });
    }
  }

  function writeToTerm(entry, data) {
    if (!data) { return; }
    if (!entry.opened) {
      entry.pending.push(data);
      return;
    }
    var stickBottom = isNearBottom(entry);
    entry.term.write(data, function () {
      writtenChars += data.length;
      post({ type: 'written', chars: writtenChars });
      if (stickBottom) {
        try { entry.term.scrollToBottom(); } catch (e) { }
      }
    });
  }

  function ensure(id) {
    id = String(id);
    if (terms[id]) { return terms[id]; }
    var element = document.createElement('div');
    element.className = 'term-instance';
    element.style.display = 'none';
    host.appendChild(element);

    var term = new Terminal({
      fontFamily: 'Cascadia Code, Consolas, monospace',
      fontSize: 13,
      lineHeight: 1.15,
      cursorBlink: true,
      scrollback: 6000,
      allowProposedApi: false,
      theme: {
        background: '#0d1117',
        foreground: '#e6edf3',
        cursor: '#58a6ff',
        cursorAccent: '#0d1117',
        selectionBackground: '#264f78',
        black: '#161b22',
        red: '#ff7b72',
        green: '#7ee787',
        yellow: '#d29922',
        blue: '#79c0ff',
        magenta: '#d2a8ff',
        cyan: '#76e3ea',
        white: '#e6edf3',
        brightBlack: '#6e7681',
        brightRed: '#ffa198',
        brightGreen: '#56d364',
        brightYellow: '#e3b341',
        brightBlue: '#a5d6ff',
        brightMagenta: '#e2c5ff',
        brightCyan: '#b3f0ff',
        brightWhite: '#ffffff'
      }
    });
    var fit = null;
    if (typeof FitAddon !== 'undefined' && FitAddon.FitAddon) {
      fit = new FitAddon.FitAddon();
      term.loadAddon(fit);
    }

    var entry = { id: id, term: term, fit: fit, element: element, cols: 0, rows: 0, opened: false, pending: [] };
    term.onData(function (data) {
      try { term.scrollToBottom(); } catch (e) { }
      post({ type: 'input', id: id, data: data });
    });

    term.attachCustomKeyEventHandler(function (ev) {
      if (ev.type !== 'keydown') { return true; }
      var ctrlOnly = ev.ctrlKey && !ev.altKey && !ev.metaKey;
      var keyLower = (ev.key || '').toLowerCase();
      if (ctrlOnly && keyLower === 'c' && term.hasSelection()) {
        var sel = term.getSelection();
        if (sel && navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(sel).catch(function () { });
        }
        term.clearSelection();
        return false;
      }
      if (ev.ctrlKey && !ev.altKey && !ev.metaKey && keyLower === 'v') {
        if (navigator.clipboard && navigator.clipboard.readText) {
          navigator.clipboard.readText().then(function (clip) {
            if (clip) {
              try { term.scrollToBottom(); } catch (e) { }
              post({ type: 'input', id: id, data: clip });
            }
          }).catch(function () { });
          return false;
        }
      }
      return true;
    });

    terms[id] = entry;
    return entry;
  }

  function activate(id) {
    id = String(id);
    activeId = id;
    for (var key in terms) {
      if (Object.prototype.hasOwnProperty.call(terms, key)) {
        terms[key].element.style.display = key === id ? 'block' : 'none';
      }
    }
    var entry = ensure(id);
    entry.element.style.display = 'block';
    openEntryIfVisible(entry);
    scheduleFit(id);
    try { entry.term.focus(); } catch (e) { }
  }

  function dispose(id) {
    id = String(id);
    var entry = terms[id];
    if (!entry) { return; }
    try { entry.term.dispose(); } catch (e) { }
    try { entry.element.remove(); } catch (e) { }
    delete terms[id];
    if (activeId === id) { activeId = null; }
  }

  host.addEventListener('mousedown', function () {
    if (activeId && terms[activeId] && terms[activeId].opened) {
      setTimeout(function () {
        if (activeId && terms[activeId] && terms[activeId].opened) {
          try { terms[activeId].term.focus(); } catch (e) { }
        }
      }, 0);
    }
  });

  window.chrome.webview.addEventListener('message', function (event) {
    var message = event.data;
    if (!message || typeof message !== 'object') { return; }
    if (message.type === 'output') {
      writeToTerm(ensure(message.id), message.data);
    } else if (message.type === 'clear') {
      var c = ensure(message.id);
      c.pending.length = 0;
      if (c.opened) { c.term.clear(); }
    } else if (message.type === 'reset') {
      var r = ensure(message.id);
      r.pending.length = 0;
      if (r.opened) { r.term.reset(); }
    } else if (message.type === 'activate') {
      activate(message.id);
    } else if (message.type === 'dispose') {
      dispose(message.id);
    } else if (message.type === 'focus') {
      if (activeId && terms[activeId] && terms[activeId].opened) {
        try { terms[activeId].term.focus(); } catch (e) { }
      }
    } else if (message.type === 'fit') {
      if (activeId) { scheduleFit(activeId); }
    }
  });

  window.addEventListener('resize', function () {
    if (activeId) { scheduleFit(activeId); }
  });
  if (typeof ResizeObserver !== 'undefined') {
    new ResizeObserver(function () {
      if (activeId) { scheduleFit(activeId); }
    }).observe(host);
  }
  requestAnimationFrame(function () { post({ type: 'ready' }); });
})();
