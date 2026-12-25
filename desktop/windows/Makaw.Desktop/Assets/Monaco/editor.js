(function () {
  'use strict';
  function post(message) {
    try { window.chrome.webview.postMessage(message); } catch (e) { }
  }
  window.addEventListener('error', function (event) {
    var msg = String(event && event.message ? event.message : 'Monaco script error');
    if (/ResizeObserver loop/i.test(msg)) { return; }
    post({ type: editor ? 'warning' : 'error', message: msg });
  });
  window.addEventListener('unhandledrejection', function (event) {
    var msg = event && event.reason ? String(event.reason) : 'Unhandled rejection';
    if (/ResizeObserver loop/i.test(msg)) { return; }
    post({ type: editor ? 'warning' : 'error', message: msg });
  });

  if (typeof require === 'undefined') {
    post({ type: 'error', message: 'Monaco AMD loader did not load.' });
    return;
  }

  window.MonacoEnvironment = {
    baseUrl: 'https://makaw.monaco/',
    getWorkerUrl: function () {
      var code = "self.MonacoEnvironment = { baseUrl: 'https://makaw.monaco/' }; importScripts('https://makaw.monaco/vs/base/worker/workerMain.js');";
      return URL.createObjectURL(new Blob([code], { type: 'text/javascript' }));
    }
  };
  require.config({ paths: { vs: 'https://makaw.monaco/vs' } });

  var host = document.getElementById('editor');
  var splitDivider = document.getElementById('split-divider');
  var splitHost = document.getElementById('split-editor');
  var diffHost = document.getElementById('diff-editor');

  var editor = null;
  var splitEditor = null;
  var diffEditor = null;
  var models = Object.create(null); // normalized lowercase path -> { model, viewState, originalPath }
  var activeKey = null;
  var splitKey = null;
  var suppressChange = false;
  var currentTheme = 'vs-dark';

  var lspSeq = 0;
  var lspWaiters = Object.create(null);

  function keyForPath(path) {
    return String(path || '').toLowerCase();
  }

  function uriForPath(path) {
    var normalized = String(path || 'untitled.txt').replace(/\\/g, '/');
    if (!normalized.startsWith('/')) {
      normalized = '/' + normalized;
    }
    return monaco.Uri.parse('file://' + encodeURI(normalized));
  }

  function getOrCreateEntry(path, language, text) {
    var key = keyForPath(path);
    var entry = models[key];
    if (!entry) {
      var uri = uriForPath(path);
      var existing = monaco.editor.getModel(uri);
      var model = existing || monaco.editor.createModel(text || '', language || 'plaintext', uri);
      if (existing) {
        if (language && existing.getLanguageId() !== language) {
          monaco.editor.setModelLanguage(existing, language);
        }
        if (typeof text === 'string' && existing.getValue() !== text) {
          suppressChange = true;
          try { existing.setValue(text); } finally { suppressChange = false; }
        }
      }
      entry = { model: model, viewState: null, originalPath: path };
      models[key] = entry;
    } else {
      entry.originalPath = path;
      if (language && entry.model.getLanguageId() !== language) {
        monaco.editor.setModelLanguage(entry.model, language);
      }
      if (typeof text === 'string' && entry.model.getValue() !== text) {
        suppressChange = true;
        try { entry.model.setValue(text); } finally { suppressChange = false; }
      }
    }
    return entry;
  }

  function emitMarkersForActive() {
    if (!editor || !activeKey || !models[activeKey]) {
      return;
    }
    var entry = models[activeKey];
    var raw = monaco.editor.getModelMarkers({ resource: entry.model.uri }) || [];
    var errors = 0;
    var warnings = 0;
    var items = [];
    for (var i = 0; i < raw.length; i++) {
      var m = raw[i];
      var sev = 'info';
      if (m.severity === monaco.MarkerSeverity.Error) {
        errors++;
        sev = 'error';
      } else if (m.severity === monaco.MarkerSeverity.Warning) {
        warnings++;
        sev = 'warning';
      } else {
        continue;
      }
      if (items.length < 80) {
        items.push({
          startLine: m.startLineNumber,
          startColumn: m.startColumn,
          endLine: m.endLineNumber,
          endColumn: m.endColumn,
          severity: sev,
          message: String(m.message || ''),
          source: String(m.source || m.owner || 'monaco')
        });
      }
    }
    post({
      type: 'markers',
      path: entry.originalPath,
      errors: errors,
      warnings: warnings,
      items: items
    });
  }

  function applyEditorOptions(opts) {
    if (!editor || !opts) { return; }
    var editorOpts = {};
    if (typeof opts.wordWrap === 'boolean') {
      editorOpts.wordWrap = opts.wordWrap ? 'on' : 'off';
    }
    if (typeof opts.readOnly === 'boolean') {
      editorOpts.readOnly = opts.readOnly;
    }
    if (typeof opts.minimap === 'boolean') {
      editorOpts.minimap = { enabled: opts.minimap };
    }
    if (typeof opts.fontSize === 'number' && opts.fontSize >= 9 && opts.fontSize <= 28) {
      editorOpts.fontSize = opts.fontSize;
      editorOpts.lineHeight = Math.round(opts.fontSize * 1.48);
    }
    editor.updateOptions(editorOpts);
    if (splitEditor) {
      var splitOpts = Object.assign({}, editorOpts, { readOnly: true });
      splitEditor.updateOptions(splitOpts);
    }
    if (typeof opts.theme === 'string' && opts.theme !== currentTheme) {
      currentTheme = opts.theme;
      monaco.editor.setTheme(currentTheme);
      var light = currentTheme === 'vs';
      document.body.style.background = light ? '#ffffff' : '#0d1117';
      splitDivider.style.background = light ? '#d0d7de' : '#30363d';
    }
  }

  function exitDiffLayout() {
    if (diffHost.style.display !== 'none') {
      diffHost.style.display = 'none';
      host.style.display = 'block';
      if (splitKey && splitEditor) {
        splitDivider.style.display = 'block';
        splitHost.style.display = 'block';
      }
      if (editor) { editor.layout(); }
    }
  }

  function requestHostLsp(method, model, position) {
    if (!activeKey || !models[activeKey]) { return Promise.resolve(null); }
    var reqId = 'lsp-' + (++lspSeq);
    var path = models[activeKey].originalPath;
    for (var k in models) {
      if (Object.prototype.hasOwnProperty.call(models, k) && models[k].model.uri.toString() === model.uri.toString()) {
        path = models[k].originalPath;
        break;
      }
    }
    return new Promise(function (resolve) {
      var timer = setTimeout(function () {
        delete lspWaiters[reqId];
        resolve(null);
      }, 2200);
      lspWaiters[reqId] = function (data) {
        clearTimeout(timer);
        resolve(data || null);
      };
      post({
        type: 'lspRequest',
        reqId: reqId,
        method: method,
        path: path,
        line: position ? position.lineNumber : 1,
        col: position ? position.column : 1
      });
    });
  }

  function registerLspBridge() {
    monaco.languages.registerCompletionItemProvider('*', {
      provideCompletionItems: function (model, position) {
        var word = model.getWordUntilPosition(position);
        var range = {
          startLineNumber: position.lineNumber,
          endLineNumber: position.lineNumber,
          startColumn: word.startColumn,
          endColumn: word.endColumn
        };
        return requestHostLsp('completion', model, position).then(function (data) {
          if (!Array.isArray(data) || data.length === 0) { return { suggestions: [] }; }
          var suggestions = data.map(function (it) {
            return {
              label: it.label || '',
              detail: it.detail || '',
              insertText: it.insertText || it.label || '',
              kind: it.kind || monaco.languages.CompletionItemKind.Text,
              range: range
            };
          });
          return { suggestions: suggestions };
        });
      }
    });

    monaco.languages.registerHoverProvider('*', {
      provideHover: function (model, position) {
        return requestHostLsp('hover', model, position).then(function (data) {
          if (!data || !data.markdown) { return null; }
          return { contents: [{ value: String(data.markdown) }] };
        });
      }
    });
  }

  function installShortcutForwarder() {
    window.addEventListener('keydown', function (e) {
      var ctrl = e.ctrlKey && !e.altKey && !e.metaKey;
      var ctrlAlt = e.ctrlKey && e.altKey && !e.metaKey;
      var key = (e.key || '').toLowerCase();
      var cmd = null;
      if (ctrl && !e.shiftKey) {
        if (key === 'o') { cmd = 'StudioOpenSingleFile'; }
        else if (key === 's') { cmd = 'StudioSave'; }
        else if (key === 'w') { cmd = 'StudioClose'; }
        else if (key === 'k') { cmd = 'CommandPalette'; }
        else if (key === 'p') { cmd = 'StudioQuickOpenFile'; }
        else if (key === 'b') { cmd = 'ToggleSidebar'; }
        else if (key === 'g') { cmd = 'StudioGotoLine'; }
        else if (e.key === '=' || e.key === '+') { cmd = 'StudioZoomIn'; }
        else if (e.key === '-') { cmd = 'StudioZoomOut'; }
        else if (key === '0') { cmd = 'StudioZoomReset'; }
        else if (e.code === 'Backquote') { cmd = 'TerminalToggle'; }
        else if (key === '1') { cmd = 'Home'; }
        else if (key === '2') { cmd = 'Media'; }
        else if (key === '3') { cmd = 'Reader'; }
        else if (key === '4') { cmd = 'Browser'; }
        else if (key === '5') { cmd = 'Studio'; }
        else if (key === '6') { cmd = 'Gallery'; }
      } else if (ctrl && e.shiftKey) {
        if (key === 's') { cmd = 'StudioSaveAs'; }
        else if (key === 'p') { cmd = 'StudioQuickOpenFile'; }
        else if (key === 'b') { cmd = 'StudioBuildProject'; }
        else if (key === 'f') { cmd = 'StudioSideSearch'; }
        else if (key === 'g') { cmd = 'StudioGitHubPanel'; }
        else if (key === 'r') { cmd = 'StudioSftpExplorer'; }
        else if (key === 'e') { cmd = 'StudioEcosystem'; }
      } else if (ctrlAlt && !e.shiftKey && key === 's') {
        cmd = 'StudioSaveAll';
      } else if (e.shiftKey && e.altKey && !e.ctrlKey && !e.metaKey && key === 'f') {
        cmd = 'StudioFormatDocument';
      } else if (!e.ctrlKey && !e.shiftKey && !e.altKey && !e.metaKey) {
        if (e.key === 'F5') { cmd = 'TerminalRunFile'; }
        else if (e.key === 'F8') { cmd = 'StudioProblemsNext'; }
        else if (e.key === 'F12') { cmd = 'StudioGotoDefinition'; }
        else if (e.key === 'F2') { cmd = 'StudioRenameSymbol'; }
      }
      if (!cmd) { return; }
      e.preventDefault();
      e.stopPropagation();
      var payload = { type: 'command', name: cmd };
      if (cmd === 'StudioSave' && activeKey && models[activeKey]) {
        payload.path = models[activeKey].originalPath;
        payload.text = models[activeKey].model.getValue();
      }
      post(payload);
    }, true);
  }

  require(['vs/editor/editor.main'], function () {
    try {
      editor = monaco.editor.create(host, {
        value: '',
        language: 'plaintext',
        automaticLayout: true,
        fontFamily: 'Cascadia Code, Consolas, monospace',
        fontSize: 13.5,
        lineHeight: 20,
        tabSize: 4,
        scrollBeyondLastLine: false,
        smoothScrolling: true,
        bracketPairColorization: { enabled: true },
        minimap: { enabled: true },
        renderWhitespace: 'selection',
        wordWrap: 'off',
        theme: 'vs-dark'
      });

      registerLspBridge();
      installShortcutForwarder();

      editor.onDidChangeModelContent(function () {
        if (suppressChange || !activeKey || !models[activeKey]) { return; }
        var entry = models[activeKey];
        var pos = editor.getPosition() || { lineNumber: 1, column: 1 };
        post({
          type: 'change',
          path: entry.originalPath,
          text: entry.model.getValue(),
          line: pos.lineNumber,
          col: pos.column
        });
      });

      editor.onDidChangeCursorPosition(function (e) {
        if (!activeKey || !e || !e.position) { return; }
        post({
          type: 'cursor',
          line: e.position.lineNumber,
          col: e.position.column
        });
      });

      monaco.editor.onDidChangeMarkers(function (uris) {
        if (!activeKey || !models[activeKey]) { return; }
        var activeUri = models[activeKey].model.uri.toString();
        for (var i = 0; i < uris.length; i++) {
          if (uris[i].toString() === activeUri) {
            emitMarkersForActive();
            break;
          }
        }
      });

      window.chrome.webview.addEventListener('message', function (event) {
        var msg = event.data;
        if (!msg || typeof msg !== 'object') { return; }
        if (msg.type === 'open') {
          exitDiffLayout();
          if (activeKey && models[activeKey]) {
            models[activeKey].viewState = editor.saveViewState();
          }
          var entry = getOrCreateEntry(msg.path, msg.language, msg.text);
          activeKey = keyForPath(msg.path);
          suppressChange = true;
          try {
            editor.setModel(entry.model);
            if (entry.viewState) {
              editor.restoreViewState(entry.viewState);
            }
          } finally {
            suppressChange = false;
          }
          applyEditorOptions(msg);
          var pos = editor.getPosition() || { lineNumber: 1, column: 1 };
          post({ type: 'cursor', line: pos.lineNumber, col: pos.column });
          emitMarkersForActive();
          if (msg.focus) {
            try { editor.focus(); } catch (e) { }
          }
        } else if (msg.type === 'openSplit') {
          exitDiffLayout();
          var sEntry = getOrCreateEntry(msg.path, msg.language, msg.text);
          splitKey = keyForPath(msg.path);
          splitDivider.style.display = 'block';
          splitHost.style.display = 'block';
          if (!splitEditor) {
            splitEditor = monaco.editor.create(splitHost, {
              model: sEntry.model,
              readOnly: true,
              automaticLayout: true,
              fontFamily: 'Cascadia Code, Consolas, monospace',
              fontSize: 13.5,
              lineHeight: 20,
              scrollBeyondLastLine: false,
              minimap: { enabled: false },
              theme: currentTheme
            });
          } else {
            splitEditor.setModel(sEntry.model);
          }
          editor.layout();
          splitEditor.layout();
        } else if (msg.type === 'closeSplit') {
          splitKey = null;
          splitDivider.style.display = 'none';
          splitHost.style.display = 'none';
          if (splitEditor) { try { splitEditor.setModel(null); } catch (e) { } }
          editor.layout();
        } else if (msg.type === 'openDiff') {
          host.style.display = 'none';
          splitDivider.style.display = 'none';
          splitHost.style.display = 'none';
          diffHost.style.display = 'block';
          if (!diffEditor) {
            diffEditor = monaco.editor.createDiffEditor(diffHost, {
              automaticLayout: true,
              renderSideBySide: true,
              readOnly: true,
              originalEditable: false,
              scrollBeyondLastLine: false,
              fontFamily: 'Cascadia Code, Consolas, monospace',
              fontSize: 13.5
            });
          }
          var origUri = monaco.Uri.parse('makaw-diff://orig/' + encodeURIComponent(String(msg.path || 'file')));
          var modUri = monaco.Uri.parse('makaw-diff://mod/' + encodeURIComponent(String(msg.path || 'file')));
          var origModel = monaco.editor.getModel(origUri) || monaco.editor.createModel('', msg.language || 'plaintext', origUri);
          var modModel = monaco.editor.getModel(modUri) || monaco.editor.createModel('', msg.language || 'plaintext', modUri);
          monaco.editor.setModelLanguage(origModel, msg.language || 'plaintext');
          monaco.editor.setModelLanguage(modModel, msg.language || 'plaintext');
          origModel.setValue(String(msg.originalText || ''));
          modModel.setValue(String(msg.modifiedText || ''));
          diffEditor.setModel({ original: origModel, modified: modModel });
          diffEditor.layout();
        } else if (msg.type === 'closeDiff') {
          exitDiffLayout();
        } else if (msg.type === 'setValue') {
          var key = keyForPath(msg.path);
          var existing = models[key];
          if (existing && typeof msg.text === 'string' && existing.model.getValue() !== msg.text) {
            suppressChange = true;
            try { existing.model.setValue(msg.text); } finally { suppressChange = false; }
          }
        } else if (msg.type === 'close') {
          var closeKey = keyForPath(msg.path);
          var target = models[closeKey];
          if (target) {
            if (activeKey === closeKey) {
              suppressChange = true;
              try { editor.setModel(null); } finally { suppressChange = false; }
              activeKey = null;
            }
            if (splitKey === closeKey && splitEditor) {
              splitKey = null;
              splitDivider.style.display = 'none';
              splitHost.style.display = 'none';
              try { splitEditor.setModel(null); } catch (e) { }
              editor.layout();
            }
            try { target.model.dispose(); } catch (e) { }
            delete models[closeKey];
          }
        } else if (msg.type === 'clearAll') {
          exitDiffLayout();
          splitKey = null;
          splitDivider.style.display = 'none';
          splitHost.style.display = 'none';
          if (splitEditor) { try { splitEditor.setModel(null); } catch (e) { } }
          suppressChange = true;
          try { editor.setModel(null); } finally { suppressChange = false; }
          activeKey = null;
          for (var k in models) {
            if (Object.prototype.hasOwnProperty.call(models, k)) {
              try { models[k].model.dispose(); } catch (e) { }
            }
          }
          models = Object.create(null);
        } else if (msg.type === 'options') {
          applyEditorOptions(msg);
        } else if (msg.type === 'gotoLine') {
          exitDiffLayout();
          if (activeKey && models[activeKey]) {
            var ln = Math.max(1, Number(msg.line) || 1);
            var col = Math.max(1, Number(msg.col) || 1);
            editor.setPosition({ lineNumber: ln, column: col });
            editor.revealLineInCenter(ln);
            try { editor.focus(); } catch (e) { }
          }
        } else if (msg.type === 'revealOffset') {
          exitDiffLayout();
          if (activeKey && models[activeKey]) {
            var model = models[activeKey].model;
            var offset = Math.max(0, Number(msg.offset) || 0);
            var len = Math.max(0, Number(msg.length) || 0);
            var startPos = model.getPositionAt(offset);
            var endPos = model.getPositionAt(offset + len);
            var range = new monaco.Range(startPos.lineNumber, startPos.column, endPos.lineNumber, endPos.column);
            editor.setSelection(range);
            editor.revealRangeInCenter(range);
            try { editor.focus(); } catch (e) { }
          }
        } else if (msg.type === 'nextMarker') {
          exitDiffLayout();
          if (activeKey && models[activeKey]) {
            var activeModel = models[activeKey].model;
            var markers = (monaco.editor.getModelMarkers({ resource: activeModel.uri }) || []).filter(function (m) {
              return m.severity === monaco.MarkerSeverity.Error || m.severity === monaco.MarkerSeverity.Warning;
            });
            if (markers.length > 0) {
              markers.sort(function (a, b) {
                return a.startLineNumber !== b.startLineNumber
                  ? a.startLineNumber - b.startLineNumber
                  : a.startColumn - b.startColumn;
              });
              var cur = editor.getPosition() || { lineNumber: 1, column: 1 };
              var chosen = markers[0];
              for (var idx = 0; idx < markers.length; idx++) {
                var mk = markers[idx];
                if (mk.startLineNumber > cur.lineNumber ||
                  (mk.startLineNumber === cur.lineNumber && mk.startColumn > cur.column)) {
                  chosen = mk;
                  break;
                }
              }
              editor.setPosition({ lineNumber: chosen.startLineNumber, column: chosen.startColumn });
              editor.revealLineInCenter(chosen.startLineNumber);
              try { editor.focus(); } catch (e) { }
            }
          }
        } else if (msg.type === 'toggleComment') {
          if (activeKey && models[activeKey]) {
            editor.trigger('makaw', 'editor.action.commentLine', null);
          }
        } else if (msg.type === 'editorAction') {
          if (activeKey && models[activeKey]) {
            var act = msg.action;
            if (act === 'undo') { editor.trigger('makaw', 'undo', null); }
            else if (act === 'redo') { editor.trigger('makaw', 'redo', null); }
            else if (act === 'commentLine') { editor.trigger('makaw', 'editor.action.commentLine', null); }
            else if (act === 'duplicateLine') { editor.trigger('makaw', 'editor.action.copyLinesDownAction', null); }
            else if (act === 'formatDocument') {
              var fmtAction = editor.getAction && editor.getAction('editor.action.formatDocument');
              if (fmtAction) { fmtAction.run(); }
              else { editor.trigger('makaw', 'editor.action.formatDocument', null); }
            }
            else if (act === 'find') { editor.trigger('makaw', 'actions.find', null); }
            else if (act === 'replace') { editor.trigger('makaw', 'editor.action.startFindReplaceAction', null); }
            try { editor.focus(); } catch (e) { }
          }
        } else if (msg.type === 'setHostMarkers') {
          var hostKey = keyForPath(msg.path);
          var hostEntry = models[hostKey];
          if (hostEntry) {
            var owner = msg.owner ? String(msg.owner) : 'makaw-host';
            var converted = [];
            var rawList = Array.isArray(msg.markers) ? msg.markers : [];
            for (var j = 0; j < rawList.length; j++) {
              var item = rawList[j];
              converted.push({
                startLineNumber: Math.max(1, Number(item.startLine) || 1),
                startColumn: Math.max(1, Number(item.startColumn) || 1),
                endLineNumber: Math.max(1, Number(item.endLine) || 1),
                endColumn: Math.max(1, Number(item.endColumn) || 2),
                severity: item.severity === 'warning' ? monaco.MarkerSeverity.Warning : monaco.MarkerSeverity.Error,
                message: String(item.message || 'Syntax error'),
                source: String(item.source || owner)
              });
            }
            monaco.editor.setModelMarkers(hostEntry.model, owner, converted);
          }
        } else if (msg.type === 'lspResponse') {
          var waiter = lspWaiters[msg.reqId];
          if (waiter) {
            delete lspWaiters[msg.reqId];
            waiter(msg.data);
          }
        } else if (msg.type === 'focus') {
          try { editor.focus(); } catch (e) { }
        }
      });

      requestAnimationFrame(function () { post({ type: 'ready' }); });
    } catch (err) {
      post({ type: 'error', message: String(err && err.message ? err.message : err) });
    }
  }, function (err) {
    post({ type: 'error', message: 'Failed to load Monaco: ' + String(err && err.message ? err.message : err) });
  });
})();
