(function (global) {
  'use strict';

  var NS = 'http://www.w3.org/1998/Math/MathML';

  var SYMBOLS = {
    alpha: 'α', beta: 'β', gamma: 'γ', delta: 'δ', epsilon: 'ϵ', varepsilon: 'ε',
    zeta: 'ζ', eta: 'η', theta: 'θ', vartheta: 'ϑ', iota: 'ι', kappa: 'κ',
    lambda: 'λ', mu: 'μ', nu: 'ν', xi: 'ξ', pi: 'π', rho: 'ρ', sigma: 'σ',
    tau: 'τ', upsilon: 'υ', phi: 'ϕ', varphi: 'φ', chi: 'χ', psi: 'ψ', omega: 'ω',
    Gamma: 'Γ', Delta: 'Δ', Theta: 'Θ', Lambda: 'Λ', Xi: 'Ξ', Pi: 'Π',
    Sigma: 'Σ', Upsilon: 'Υ', Phi: 'Φ', Psi: 'Ψ', Omega: 'Ω',
    pm: '±', mp: '∓', times: '×', div: '÷', cdot: '·', ast: '∗', star: '⋆', circ: '∘',
    leq: '≤', le: '≤', geq: '≥', ge: '≥', neq: '≠', ne: '≠', approx: '≈',
    equiv: '≡', sim: '∼', simeq: '≃', cong: '≅', propto: '∝', ll: '≪', gg: '≫',
    infty: '∞', partial: '∂', nabla: '∇', hbar: 'ℏ', ell: 'ℓ',
    forall: '∀', exists: '∃', nexists: '∄', neg: '¬', lnot: '¬', land: '∧', lor: '∨',
    'in': '∈', notin: '∉', ni: '∋', subset: '⊂', supset: '⊃', subseteq: '⊆', supseteq: '⊇',
    cup: '∪', cap: '∩', setminus: '∖', emptyset: '∅', varnothing: '∅',
    to: '→', rightarrow: '→', leftarrow: '←', leftrightarrow: '↔',
    Rightarrow: '⇒', implies: '⇒', Leftarrow: '⇐', Leftrightarrow: '⇔', iff: '⇔',
    mapsto: '↦', uparrow: '↑', downarrow: '↓', rightleftharpoons: '⇌',
    therefore: '∴', because: '∵', perp: '⊥', parallel: '∥', angle: '∠',
    dots: '…', ldots: '…', cdots: '⋯', vdots: '⋮', ddots: '⋱',
    quad: '\u2003', qquad: '\u2003\u2003'
  };

  var NARY = {
    sum: '∑', prod: '∏', coprod: '∐', int: '∫', iint: '∬', iiint: '∭',
    oint: '∮', bigcup: '⋃', bigcap: '⋂'
  };

  var LIMITS = {
    lim: 1, limsup: 1, liminf: 1, max: 1, min: 1, sup: 1, inf: 1,
    sin: 1, cos: 1, tan: 1, log: 1, ln: 1, exp: 1, det: 1, Pr: 1
  };

  var BLACKBOARD = { R: 'ℝ', N: 'ℕ', Z: 'ℤ', Q: 'ℚ', C: 'ℂ', P: 'ℙ', E: '𝔼' };

  function m(tag, attrs, children) {
    var el = document.createElementNS(NS, tag);
    if (attrs) {
      var keys = Object.keys(attrs);
      for (var i = 0; i < keys.length; i++) {
        el.setAttribute(keys[i], attrs[keys[i]]);
      }
    }
    if (children) {
      for (var j = 0; j < children.length; j++) {
        if (children[j]) el.appendChild(children[j]);
      }
    }
    return el;
  }

  function mtext(tag, txt, attrs) {
    var el = m(tag, attrs);
    el.textContent = txt;
    return el;
  }

  function wrapRow(nodes) {
    if (!nodes || nodes.length === 0) return m('mrow');
    if (nodes.length === 1) return nodes[0];
    return m('mrow', null, nodes);
  }

  function parseChemistry(raw) {
    var out = [];
    var i = 0;
    while (i < raw.length) {
      var c = raw[i];
      if (/\s/.test(c)) { i++; continue; }
      if (raw.slice(i, i + 3) === '<=>') { out.push(mtext('mo', ' ⇌ ')); i += 3; continue; }
      if (raw.slice(i, i + 2) === '->') { out.push(mtext('mo', ' → ')); i += 2; continue; }
      if ((c === '+' || c === '-') && (i === 0 || /\s/.test(raw[i - 1]))) {
        out.push(mtext('mo', ' ' + c + ' ')); i++; continue;
      }
      if (/[A-Za-z]/.test(c)) {
        var s = i++;
        while (i < raw.length && /[a-z]/.test(raw[i])) i++;
        var elem = mtext('mi', raw.slice(s, i), { mathvariant: 'normal' });
        if (i < raw.length && /[0-9]/.test(raw[i])) {
          var ds = i;
          while (i < raw.length && /[0-9]/.test(raw[i])) i++;
          elem = m('msub', null, [elem, mtext('mn', raw.slice(ds, i))]);
        }
        out.push(elem);
        continue;
      }
      if (c === '^' && out.length > 0) {
        i++;
        var cs = i;
        while (i < raw.length && /[A-Za-z0-9+\-]/.test(raw[i])) i++;
        if (i > cs) {
          var prev = out[out.length - 1];
          out[out.length - 1] = m('msup', null, [prev, mtext('mtext', raw.slice(cs, i))]);
        }
        continue;
      }
      out.push(mtext('mo', c));
      i++;
    }
    return wrapRow(out);
  }

  function skipWs(s, state) {
    while (state.pos < s.length && /\s/.test(s[state.pos])) state.pos++;
  }

  function readRawGroup(s, state) {
    skipWs(s, state);
    if (state.pos >= s.length) return '';
    if (s[state.pos] !== '{') return s[state.pos++];
    state.pos++;
    var start = state.pos;
    var depth = 1;
    while (state.pos < s.length && depth > 0) {
      if (s[state.pos] === '{') depth++;
      else if (s[state.pos] === '}') depth--;
      state.pos++;
    }
    var end = depth === 0 ? state.pos - 1 : state.pos;
    return s.slice(start, Math.max(start, end));
  }

  function readDelim(s, state) {
    skipWs(s, state);
    if (state.pos >= s.length) return ')';
    if (s[state.pos] === '\\') {
      state.pos++;
      if (state.pos < s.length && !/[A-Za-z]/.test(s[state.pos])) return s[state.pos++];
      var st = state.pos;
      while (state.pos < s.length && /[A-Za-z]/.test(s[state.pos])) state.pos++;
      var cmd = s.slice(st, state.pos);
      if (cmd === 'langle') return '⟨';
      if (cmd === 'rangle') return '⟩';
      return cmd;
    }
    return s[state.pos++];
  }

  function parseRequired(s, state) {
    skipWs(s, state);
    if (state.pos >= s.length) return m('mrow');
    if (s[state.pos] === '{') {
      state.pos++;
      var inner = parseSeq(s, state, '}');
      if (state.pos < s.length && s[state.pos] === '}') state.pos++;
      return wrapRow(inner);
    }
    var atom = parseAtom(s, state);
    return atom || m('mrow');
  }

  function parseSeq(s, state, stop) {
    var items = [];
    while (state.pos < s.length) {
      skipWs(s, state);
      if (state.pos >= s.length) break;
      if (stop && s.slice(state.pos, state.pos + stop.length) === stop) break;
      if (s[state.pos] === '}') break;
      if (stop && (s[state.pos] === '&' || s.slice(state.pos, state.pos + 2) === '\\\\' ||
        s.slice(state.pos, state.pos + 5) === '\\end{')) break;
      var node = parseWithScripts(s, state);
      if (node) items.push(node);
      else state.pos++;
    }
    return items;
  }

  function parseWithScripts(s, state) {
    var base = parseAtom(s, state);
    if (!base) return null;
    var sub = null, sup = null;
    while (true) {
      skipWs(s, state);
      if (state.pos >= s.length) break;
      if (s[state.pos] === '_' && !sub) { state.pos++; sub = parseRequired(s, state); }
      else if (s[state.pos] === '^' && !sup) { state.pos++; sup = parseRequired(s, state); }
      else break;
    }
    if (base._makawNary) {
      var op = base.node;
      if (sub && sup) return m('munderover', null, [op, sub, sup]);
      if (sub) return m('munder', null, [op, sub]);
      if (sup) return m('mover', null, [op, sup]);
      return op;
    }
    if (base._makawLim) {
      var fn = base.node;
      return sub ? m('munder', null, [fn, sub]) : fn;
    }
    if (sub && sup) return m('msubsup', null, [base, sub, sup]);
    if (sub) return m('msub', null, [base, sub]);
    if (sup) return m('msup', null, [base, sup]);
    return base;
  }

  function parseAtom(s, state) {
    skipWs(s, state);
    if (state.pos >= s.length) return null;
    var ch = s[state.pos];
    if (ch === '{') {
      state.pos++;
      var seq = parseSeq(s, state, '}');
      if (state.pos < s.length && s[state.pos] === '}') state.pos++;
      return wrapRow(seq);
    }
    if (ch === '\\') {
      state.pos++;
      if (state.pos >= s.length) return mtext('mo', '\\');
      if (!/[A-Za-z]/.test(s[state.pos])) {
        var esc = s[state.pos++];
        return mtext('mo', SYMBOLS[esc] || esc);
      }
      var st = state.pos;
      while (state.pos < s.length && /[A-Za-z]/.test(s[state.pos])) state.pos++;
      var cmd = s.slice(st, state.pos);
      return parseCmd(cmd, s, state);
    }
    if (/[0-9]/.test(ch)) {
      var ns = state.pos;
      while (state.pos < s.length && /[0-9.]/.test(s[state.pos])) state.pos++;
      return mtext('mn', s.slice(ns, state.pos));
    }
    state.pos++;
    if (/[A-Za-z]/.test(ch)) return mtext('mi', ch);
    return mtext('mo', ch === '-' ? '−' : ch);
  }

  function parseCmd(cmd, s, state) {
    if (cmd === 'frac' || cmd === 'dfrac' || cmd === 'tfrac') {
      return m('mfrac', null, [parseRequired(s, state), parseRequired(s, state)]);
    }
    if (cmd === 'binom') {
      return m('mrow', null, [
        mtext('mo', '('),
        m('mfrac', { linethickness: '0' }, [parseRequired(s, state), parseRequired(s, state)]),
        mtext('mo', ')')
      ]);
    }
    if (cmd === 'sqrt') {
      skipWs(s, state);
      var idx = null;
      if (s[state.pos] === '[') {
        state.pos++;
        idx = wrapRow(parseSeq(s, state, ']'));
        if (s[state.pos] === ']') state.pos++;
      }
      var rad = parseRequired(s, state);
      return idx ? m('mroot', null, [rad, idx]) : m('msqrt', null, [rad]);
    }
    if (cmd === 'text' || cmd === 'textrm' || cmd === 'mathrm' || cmd === 'mbox' || cmd === 'operatorname') {
      return mtext('mtext', readRawGroup(s, state));
    }
    if (cmd === 'mathbf' || cmd === 'boldsymbol') {
      return m('mstyle', { mathvariant: 'bold' }, [parseRequired(s, state)]);
    }
    if (cmd === 'mathbb') {
      var raw = readRawGroup(s, state);
      var mapped = '';
      for (var i = 0; i < raw.length; i++) mapped += BLACKBOARD[raw[i]] || raw[i];
      return mtext('mi', mapped);
    }
    if (cmd === 'ce') return parseChemistry(readRawGroup(s, state));
    if (cmd === 'hat' || cmd === 'tilde' || cmd === 'vec' || cmd === 'bar' || cmd === 'overline' || cmd === 'dot' || cmd === 'ddot') {
      var chMap = { hat: '^', tilde: '~', vec: '→', bar: '¯', overline: '¯', dot: '˙', ddot: '¨' };
      return m('mover', null, [parseRequired(s, state), mtext('mo', chMap[cmd])]);
    }
    if (cmd === 'underline') return m('munder', null, [parseRequired(s, state), mtext('mo', '_')]);
    if (cmd === 'left') {
      var ld = readDelim(s, state);
      var body = wrapRow(parseSeq(s, state, '\\right'));
      var rd = ')';
      if (s.slice(state.pos, state.pos + 6) === '\\right') {
        state.pos += 6;
        rd = readDelim(s, state);
      }
      var parts = [];
      if (ld !== '.') parts.push(mtext('mo', ld));
      parts.push(body);
      if (rd !== '.') parts.push(mtext('mo', rd));
      return m('mrow', null, parts);
    }
    if (cmd === 'begin') {
      var env = readRawGroup(s, state).trim();
      var endMarker = '\\end{' + env + '}';
      var rows = [];
      var curRow = [];
      while (state.pos < s.length && s.slice(state.pos, state.pos + endMarker.length) !== endMarker) {
        var cellNodes = parseSeq(s, state, 'MATRIX_STOP');
        curRow.push(m('mtd', null, [wrapRow(cellNodes)]));
        skipWs(s, state);
        if (s.slice(state.pos, state.pos + 2) === '\\\\') {
          state.pos += 2;
          rows.push(m('mtr', null, curRow));
          curRow = [];
        } else if (s[state.pos] === '&') {
          state.pos++;
        } else if (s.slice(state.pos, state.pos + endMarker.length) === endMarker) {
          break;
        } else if (state.pos < s.length) {
          state.pos++;
        }
      }
      if (curRow.length > 0) rows.push(m('mtr', null, curRow));
      if (s.slice(state.pos, state.pos + endMarker.length) === endMarker) state.pos += endMarker.length;
      var tbl = m('mtable', { rowspacing: '0.35em', columnspacing: '0.8em' }, rows);
      var delims = { bmatrix: ['[', ']'], pmatrix: ['(', ')'], vmatrix: ['|', '|'], Bmatrix: ['{', '}'], Vmatrix: ['‖', '‖'], cases: ['{', ''] };
      var d = delims[env] || ['', ''];
      var parts = [];
      if (d[0]) parts.push(mtext('mo', d[0]));
      parts.push(tbl);
      if (d[1]) parts.push(mtext('mo', d[1]));
      return m('mrow', null, parts);
    }
    if (NARY[cmd]) return { _makawNary: true, node: mtext('mo', NARY[cmd], { largeop: 'true' }) };
    if (LIMITS[cmd]) return { _makawLim: true, node: mtext('mi', cmd, { mathvariant: 'normal' }) };
    if (SYMBOLS[cmd]) return mtext('mo', SYMBOLS[cmd]);
    return mtext('mtext', cmd);
  }

  function renderLatexToMathElement(latex, displayBlock) {
    var clean = String(latex || '').trim();
    var state = { pos: 0 };
    var nodes = parseSeq(clean, state, null);
    return m('math', { xmlns: NS, display: displayBlock ? 'block' : 'inline' }, nodes);
  }

  global.MakawMath2D = {
    renderToMathElement: renderLatexToMathElement
  };
})(window);
