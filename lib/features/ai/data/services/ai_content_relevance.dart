/// Deterministic content classifier and context-aware action planner for
/// Makaw AI (Android port of Windows `AiContentRelevanceService`).
/// Determines the primary nature of the latest AI reply/attachments,
/// ranks relevant studio destinations, and surfaces tailored 1-click
/// follow-up transformations ("Smart Tools").
library;

enum AiAssistantMode {
  auto,
  academic,
  code,
  data,
  slides,
  mathLatex,
  vision,
}

extension AiAssistantModeX on AiAssistantMode {
  String get label => switch (this) {
        AiAssistantMode.auto => 'Auto',
        AiAssistantMode.academic => 'Academic',
        AiAssistantMode.code => 'Code',
        AiAssistantMode.data => 'Data & Sheets',
        AiAssistantMode.slides => 'Slides',
        AiAssistantMode.mathLatex => 'Math & TeX',
        AiAssistantMode.vision => 'Vision',
      };

  /// Persisted tag (mirrors the Windows combo tags).
  String get tag => switch (this) {
        AiAssistantMode.auto => 'Auto',
        AiAssistantMode.academic => 'Academic',
        AiAssistantMode.code => 'Code',
        AiAssistantMode.data => 'Data',
        AiAssistantMode.slides => 'Slides',
        AiAssistantMode.mathLatex => 'MathLatex',
        AiAssistantMode.vision => 'Vision',
      };

  static AiAssistantMode fromTag(String? tag) {
    for (final m in AiAssistantMode.values) {
      if (m.tag.toLowerCase() == (tag ?? '').trim().toLowerCase()) return m;
    }
    return AiAssistantMode.auto;
  }
}

enum AiContentKind {
  empty,
  document,
  tableData,
  slideDeck,
  code,
  shellScript,
  mathLatex,
  svgDiagram,
  imageVision,
}

enum AiWorkspaceTarget { docs, sheets, slides, latex, anvil }

class AiSmartToolAction {
  final String id;
  final String label;
  final String tooltip;
  final String prompt;
  final bool immediateSend;
  final AiAssistantMode? switchMode;

  const AiSmartToolAction({
    required this.id,
    required this.label,
    required this.tooltip,
    required this.prompt,
    required this.immediateSend,
    this.switchMode,
  });
}

class AiContentAnalysis {
  final AiContentKind primaryKind;
  final String badgeText;
  final String? detectedCodeLang;
  final List<AiWorkspaceTarget> relevantTargets;
  final List<AiSmartToolAction> smartTools;

  const AiContentAnalysis({
    required this.primaryKind,
    required this.badgeText,
    this.detectedCodeLang,
    this.relevantTargets = const [],
    this.smartTools = const [],
  });
}

abstract final class AiContentRelevanceService {
  static final RegExp _fencedLangRe =
      RegExp(r'```([A-Za-z0-9_+#.-]*)[ \t]*\n');
  static final RegExp _pipeRowRe = RegExp(r'^\|.+\|\s*$', multiLine: true);
  static final RegExp _slideHeadingRe =
      RegExp(r'^\s*(?:#{1,3}\s*)?slide\s+\d+\b', multiLine: true, caseSensitive: false);
  static final RegExp _hrRuleRe = RegExp(r'^---\s*$', multiLine: true);
  static final RegExp _mathBlockRe = RegExp(
    r'\$\$[\s\S]+?\$\$|\\begin\{(?:equation|align|matrix|bmatrix|pmatrix|theorem|proof)\}',
  );
  static final RegExp _formulaRe = RegExp(
    r'(?:^|\n)\s*(?:SUM|AVERAGE|IF|VLOOKUP)|=\s*(?:SUM|AVERAGE|IF|COUNTIF)\s*\(',
    caseSensitive: false,
  );

  static String buildModeInstruction(AiAssistantMode mode) => switch (mode) {
        AiAssistantMode.academic =>
          '\n\n[ACTIVE SPECIALIZATION: ACADEMIC & DOCS PRO] Structure output as publication-ready academic prose with clear section headings and clean editable Markdown. Cite ONLY sources provided in attached/open material or verified canonical works (never fabricate DOIs, URLs, or nonexistent citations; insert `[Citation needed]` if a claim needs a source not supplied).',
        AiAssistantMode.code =>
          '\n\n[ACTIVE SPECIALIZATION: CODE & ANVIL IDE] Prioritize clean, runnable, modular code in syntax-tagged fenced blocks (\`\`\`python, \`\`\`dart, \`\`\`bash, etc.) with concise complexity notes, edge-case handling, and direct terminal commands.',
        AiAssistantMode.data =>
          '\n\n[ACTIVE SPECIALIZATION: DATA & SHEETS MODELING] Present datasets and financial/analytical models as clean GFM pipe tables (| Col | Col |) with explicit Excel formulas (=SUM(...), =AVERAGE(...), =IF(...), =VLOOKUP(...)) ready to open directly in Makaw Sheets.',
        AiAssistantMode.slides =>
          '\n\n[ACTIVE SPECIALIZATION: PRESENTATION DECK] Format output as a structured presentation deck using `## Slide 1: Title`, `## Slide 2: Title`, concise scannable bullets (max 4 per slide), **Speaker Notes:** under each slide, and clear visual callouts.',
        AiAssistantMode.mathLatex =>
          '\n\n[ACTIVE SPECIALIZATION: MATH & LATEX WORKBENCH] Present rigorous step-by-step proofs and derivations using clean TeX math (\$...\$, \$\$...\$\$) or a complete compilable \\documentclass document ready for Makaw LaTeX.',
        AiAssistantMode.vision =>
          "\n\n[ACTIVE SPECIALIZATION: IRIS PHOTO & VISUAL ANALYSIS] Analyze lighting, exposure histogram balance, color harmony, sharpness, composition, OCR text, and give concrete non-destructive adjustment recommendations.",
        AiAssistantMode.auto => '',
      };

  static AiContentAnalysis analyze({
    String? lastReply,
    bool hasImageAttach = false,
    bool hasRepoAttach = false,
    bool hasAnyAttach = false,
    String activeWorkspaceHint = 'general',
    AiAssistantMode mode = AiAssistantMode.auto,
  }) {
    if (lastReply == null || lastReply.trim().isEmpty) {
      return _buildEmptyAnalysis(
        hasImageAttach,
        hasRepoAttach,
        hasAnyAttach,
        activeWorkspaceHint,
        mode,
      );
    }

    final text = lastReply.trim();
    final langMatches = _fencedLangRe.allMatches(text).toList();
    final hasCodeBlock = langMatches.isNotEmpty;
    var rawLang = hasCodeBlock ? langMatches.first.group(1)?.trim().toLowerCase() : null;
    if (rawLang != null && rawLang.isEmpty) rawLang = null;

    final isSvg = rawLang == 'svg' ||
        text.toLowerCase().contains('<svg');
    const shellLangs = {
      'bash', 'sh', 'shell', 'zsh', 'powershell', 'ps1', 'pwsh', 'cmd', 'bat',
    };
    final isShell = rawLang != null && shellLangs.contains(rawLang);
    final isLatexBlock =
        rawLang == 'latex' || rawLang == 'tex' || text.contains(r'\documentclass');
    final pipeRows = _pipeRowRe.allMatches(text).length;
    final hasTable = pipeRows >= 2 || _formulaRe.hasMatch(text);
    final slideHeadings = _slideHeadingRe.allMatches(text).length;
    final hrCount = _hrRuleRe.allMatches(text).length;
    final hasSlides = slideHeadings >= 2 ||
        (text.toLowerCase().contains('speaker notes') && hrCount >= 2);
    final hasMath = isLatexBlock || _mathBlockRe.hasMatch(text);
    final isCodePrimary = (hasCodeBlock && !isSvg && !isLatexBlock) || isShell;

    var primaryKind = AiContentKind.document;
    String badgeText;
    if (isShell) {
      primaryKind = AiContentKind.shellScript;
      badgeText = 'Shell · ${rawLang.toUpperCase()}';
    } else if (isLatexBlock ||
        (hasMath && !isCodePrimary && !hasSlides && !hasTable)) {
      primaryKind = AiContentKind.mathLatex;
      badgeText = 'Math & TeX';
    } else if (hasSlides) {
      primaryKind = AiContentKind.slideDeck;
      badgeText = slideHeadings >= 2 ? 'Slide Deck ($slideHeadings)' : 'Presentation';
    } else if (hasTable &&
        (!isCodePrimary ||
            text.indexOf('|') < text.indexOf('```'))) {
      primaryKind = AiContentKind.tableData;
      badgeText = 'Data & Formulas';
    } else if (isCodePrimary) {
      primaryKind = AiContentKind.code;
      badgeText = (rawLang == null || rawLang.isEmpty)
          ? 'Code Snippet'
          : 'Code · ${rawLang.toUpperCase()}';
    } else if (isSvg && text.length < 2500) {
      primaryKind = AiContentKind.svgDiagram;
      badgeText = 'Vector Diagram';
    } else if (hasImageAttach || activeWorkspaceHint == 'iris') {
      primaryKind = AiContentKind.imageVision;
      badgeText = 'Vision Critique';
    } else {
      primaryKind = AiContentKind.document;
      badgeText =
          mode == AiAssistantMode.academic ? 'Academic Draft' : 'Document';
    }

    final targets = <AiWorkspaceTarget>[];
    switch (primaryKind) {
      case AiContentKind.shellScript:
        targets.addAll([AiWorkspaceTarget.anvil, AiWorkspaceTarget.docs]);
      case AiContentKind.code:
        targets.add(AiWorkspaceTarget.anvil);
        if (hasTable) targets.add(AiWorkspaceTarget.sheets);
        targets.add(AiWorkspaceTarget.docs);
      case AiContentKind.tableData:
        targets.add(AiWorkspaceTarget.sheets);
        if (isCodePrimary) targets.add(AiWorkspaceTarget.anvil);
        targets.add(AiWorkspaceTarget.docs);
      case AiContentKind.slideDeck:
        targets.addAll([AiWorkspaceTarget.slides, AiWorkspaceTarget.docs]);
      case AiContentKind.mathLatex:
        targets.addAll([AiWorkspaceTarget.latex, AiWorkspaceTarget.docs]);
      case AiContentKind.svgDiagram:
      case AiContentKind.imageVision:
        targets.addAll([AiWorkspaceTarget.docs, AiWorkspaceTarget.slides]);
      default:
        targets.add(AiWorkspaceTarget.docs);
        if (hasTable) targets.add(AiWorkspaceTarget.sheets);
        if (hasMath) targets.add(AiWorkspaceTarget.latex);
    }

    return AiContentAnalysis(
      primaryKind: primaryKind,
      badgeText: badgeText,
      detectedCodeLang: rawLang,
      relevantTargets: targets,
      smartTools: _buildFollowupTools(primaryKind, rawLang),
    );
  }

  static AiContentAnalysis _buildEmptyAnalysis(
    bool hasImageAttach,
    bool hasRepoAttach,
    bool hasAnyAttach,
    String activeWorkspaceHint,
    AiAssistantMode mode,
  ) {
    if (hasImageAttach || activeWorkspaceHint == 'iris') {
      return AiContentAnalysis(
        primaryKind: AiContentKind.empty,
        badgeText: hasImageAttach ? 'Photo Attached · Ready' : 'Iris Context · Ready',
        smartTools: const [
          AiSmartToolAction(
            id: 'vision_critique',
            label: 'Color & Histogram Critique',
            tooltip: 'Critique exposure, tone curve, color harmony, and composition',
            prompt:
                "Provide a technical critique of this photo's exposure, histogram balance, color harmony, and sharpness.",
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'vision_retouch',
            label: 'Non-Destructive Retouch Plan',
            tooltip:
                'Get exact Iris slider values (Exposure, Contrast, Warmth, Clarity)',
            prompt:
                'Recommend exact non-destructive adjustment slider targets (Exposure, Highlights, Shadows, Contrast, Vibrance, Warmth, Sharpen, Vignette) for this photo.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'vision_ocr',
            label: 'Transcribe Visible Text',
            tooltip: 'Extract clean readable text from labels, slides, or charts',
            prompt:
                'Extract and organize all visible text, numbers, and labels from this image accurately.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'vision_alt',
            label: 'Accessible Alt-Text',
            tooltip: 'Generate concise & detailed accessibility descriptions',
            prompt:
                'Write both a concise 1-sentence alt-text and a detailed visual description for this image.',
            immediateSend: true,
          ),
        ],
      );
    }

    if (hasRepoAttach || activeWorkspaceHint == 'anvil') {
      return AiContentAnalysis(
        primaryKind: AiContentKind.empty,
        badgeText: hasRepoAttach ? 'Repo Context · Ready' : 'Anvil IDE · Ready',
        smartTools: const [
          AiSmartToolAction(
            id: 'anvil_debug',
            label: 'Find Bugs & Fix',
            tooltip: 'Inspect active file / terminal error and output complete fix',
            prompt:
                'Inspect the active code and recent terminal output, identify root causes, and output a clean corrected implementation.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'anvil_tests',
            label: 'Generate Unit Tests',
            tooltip: 'Write deterministic unit tests covering edge cases',
            prompt:
                'Write comprehensive unit tests covering normal behavior, boundary inputs, and error conditions for the active file.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'anvil_explain',
            label: 'Explain Architecture',
            tooltip: 'Summarize control flow, complexity, and dependencies',
            prompt:
                'Explain how this code works step by step, including time/space complexity and key edge cases.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'anvil_script',
            label: 'Write CLI / Bash Script',
            tooltip: 'Draft a clean script runnable in Makaw Terminal',
            prompt: 'Write a well-structured CLI / Bash script for: ',
            immediateSend: false,
          ),
        ],
      );
    }

    if (hasAnyAttach) {
      return AiContentAnalysis(
        primaryKind: AiContentKind.empty,
        badgeText: 'Attachment · Ready',
        smartTools: const [
          AiSmartToolAction(
            id: 'att_brief',
            label: 'Executive Brief',
            tooltip: 'Summarize attached files into key findings and action items',
            prompt:
                'Synthesize the attached material into a clear executive summary with key takeaways and action items.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'att_paper',
            label: 'Draft APA 7th Response',
            tooltip: 'Write an academic response formatted for Docs Pro',
            prompt:
                'Write a structured, strictly factual academic response addressing every requirement in the attached prompt in APA 7th format, citing only supplied or verified sources (use `[Citation needed]` instead of inventing references or DOIs).',
            immediateSend: true,
            switchMode: AiAssistantMode.academic,
          ),
          AiSmartToolAction(
            id: 'att_table',
            label: 'Extract Data Model',
            tooltip: 'Convert metrics or datasets into Sheets formula tables',
            prompt:
                'Extract the quantitative data from the attached source into clean GFM tables with Excel summary formulas (=SUM, =AVERAGE, =IF).',
            immediateSend: true,
            switchMode: AiAssistantMode.data,
          ),
          AiSmartToolAction(
            id: 'att_slides',
            label: 'Build Slide Outline',
            tooltip: 'Turn the attached material into a multi-slide deck',
            prompt:
                'Create a concise 6-slide presentation deck with Slide titles, key bullets, and Speaker Notes from the attached source.',
            immediateSend: true,
            switchMode: AiAssistantMode.slides,
          ),
        ],
      );
    }

    final badge = switch (mode) {
      AiAssistantMode.academic => 'Mode · Academic',
      AiAssistantMode.code => 'Mode · Code',
      AiAssistantMode.data => 'Mode · Data & Sheets',
      AiAssistantMode.slides => 'Mode · Slides',
      AiAssistantMode.mathLatex => 'Mode · Math & TeX',
      AiAssistantMode.vision => 'Mode · Vision',
      AiAssistantMode.auto => 'Ready · Smart Assistant',
    };

    return AiContentAnalysis(
      primaryKind: AiContentKind.empty,
      badgeText: badge,
      smartTools: const [
        AiSmartToolAction(
          id: 'start_doc',
          label: 'Draft APA Paper',
          tooltip: 'Switch to Academic mode and start a structured Docs Pro draft',
          prompt:
              'Write a structured, strictly factual academic essay in APA 7th format (no fabricated DOIs or invented citations; mark `[Citation needed]` where sources are needed) on: ',
          immediateSend: false,
          switchMode: AiAssistantMode.academic,
        ),
        AiSmartToolAction(
          id: 'start_sheet',
          label: 'Build Formula Table',
          tooltip: 'Switch to Data mode to generate tables & Excel formulas',
          prompt:
              'Build a multi-column financial/analytics Markdown table with Excel formulas (=SUM, =AVERAGE, =IF) for: ',
          immediateSend: false,
          switchMode: AiAssistantMode.data,
        ),
        AiSmartToolAction(
          id: 'start_slides',
          label: 'Create Slide Deck',
          tooltip: 'Switch to Slides mode to outline a multi-slide presentation',
          prompt:
              'Create a 6-slide presentation deck with Slide 1..6 headings, concise bullets, and Speaker Notes on: ',
          immediateSend: false,
          switchMode: AiAssistantMode.slides,
        ),
        AiSmartToolAction(
          id: 'start_code',
          label: 'Write & Debug Code',
          tooltip: 'Switch to Code mode for Anvil IDE scripts & tests',
          prompt: 'Write clean, production-ready code with error handling and unit tests for: ',
          immediateSend: false,
          switchMode: AiAssistantMode.code,
        ),
        AiSmartToolAction(
          id: 'start_math',
          label: 'Solve Math & TeX',
          tooltip: 'Switch to Math/TeX mode for proofs & equations',
          prompt:
              'Derive step-by-step using LaTeX display math (\$\$...\$\$) and clean proof formatting: ',
          immediateSend: false,
          switchMode: AiAssistantMode.mathLatex,
        ),
      ],
    );
  }

  static List<AiSmartToolAction> _buildFollowupTools(
    AiContentKind kind,
    String? lang,
  ) {
    final langLabel = (lang == null || lang.isEmpty) ? 'code' : lang;
    return switch (kind) {
      AiContentKind.code || AiContentKind.shellScript => [
          AiSmartToolAction(
            id: 'code_tests',
            label: 'Generate Unit Tests',
            tooltip: 'Generate deterministic unit tests covering edge cases',
            prompt:
                'Generate comprehensive unit tests covering normal inputs, boundary values, and error paths for the $langLabel above.',
            immediateSend: true,
          ),
          const AiSmartToolAction(
            id: 'code_bugs',
            label: 'Audit Edge Cases',
            tooltip: 'Review for security, concurrency, and failure modes',
            prompt:
                'Audit the code above for edge cases, error-handling gaps, security issues, and show the hardened fix.',
            immediateSend: true,
          ),
          const AiSmartToolAction(
            id: 'code_refactor',
            label: 'Refactor & Optimize',
            tooltip: 'Improve readability, typing, and asymptotic efficiency',
            prompt:
                'Refactor and optimize the code above for clarity and performance while preserving its public contract.',
            immediateSend: true,
          ),
          const AiSmartToolAction(
            id: 'code_explain',
            label: 'Explain Step-by-Step',
            tooltip: 'Walk through control flow, complexity, and CLI usage',
            prompt:
                'Explain how the code above works line by line, including time/space complexity and an example invocation.',
            immediateSend: true,
          ),
        ],
      AiContentKind.tableData => const [
          AiSmartToolAction(
            id: 'tbl_formulas',
            label: 'Add Excel Formulas',
            tooltip: 'Add =SUM, =AVERAGE, =IF variance and % share formulas',
            prompt:
                'Enhance the table above by adding computed Total, Average, Variance, and Status columns using native Excel formulas (=SUM, =AVERAGE, =IF) ready for Makaw Sheets.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'tbl_insights',
            label: 'Executive Insights',
            tooltip: 'Analyze key trends, outliers, and top/bottom performers',
            prompt:
                'Analyze the numbers in the table above: highlight the top drivers, outliers, variance risks, and 3 concrete recommendations.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'tbl_chart',
            label: 'Visualize SVG Chart',
            tooltip: 'Generate a clean vector bar/line chart SVG of this table',
            prompt:
                'Generate a clean, well-labeled ```svg bar chart visualizing the primary metrics from the table above (explicit width/height/viewBox and high-contrast labels).',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'tbl_slides',
            label: 'Turn into Slide Deck',
            tooltip: 'Convert table findings into presentation slides',
            prompt:
                'Turn these tabular findings into a crisp 5-slide executive deck (`## Slide 1`..`## Slide 5`) with Speaker Notes.',
            immediateSend: true,
            switchMode: AiAssistantMode.slides,
          ),
        ],
      AiContentKind.slideDeck => const [
          AiSmartToolAction(
            id: 'sld_notes',
            label: 'Expand Speaker Notes',
            tooltip: 'Add timing, talking points, and transitions per slide',
            prompt:
                'Expand **Speaker Notes:** for every slide above with opening hooks, data talking points, and smooth transitions.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'sld_tighten',
            label: 'Tighten Slide Bullets',
            tooltip: 'Make every slide scannable (<=10 words per bullet)',
            prompt:
                'Rewrite the deck above so every bullet is ultra-crisp (<=10 words) while keeping all quantitative facts intact.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'sld_visuals',
            label: 'Add SVG Visual Slide',
            tooltip: 'Design an architectural or KPI SVG diagram for the deck',
            prompt:
                'Create a clean ```svg visual diagram summarizing the core thesis of this presentation deck.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'sld_qa',
            label: 'Add Anticipated Q&A',
            tooltip: 'Append 5 tough audience questions and crisp answers',
            prompt:
                'Append a final Q&A slide (`## Slide: Anticipated Q&A`) with 5 sharp stakeholder questions and concise answers.',
            immediateSend: true,
          ),
        ],
      AiContentKind.mathLatex => const [
          AiSmartToolAction(
            id: 'tex_verify',
            label: 'Verify Proof Steps',
            tooltip: 'Audit every algebraic step and boundary assumption',
            prompt:
                'Audit the derivation above step-by-step, check edge cases/domain restrictions, and verify the final result.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'tex_example',
            label: 'Add Worked Example',
            tooltip: 'Plug in concrete numerical values step-by-step',
            prompt:
                'Add a complete worked numerical example illustrating the formula/theorem above with exact intermediate values.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'tex_article',
            label: 'Full LaTeX Paper',
            tooltip: 'Wrap cleanly in \\documentclass{article} with amsmath',
            prompt:
                'Convert the entire solution into a clean, self-contained compilable LaTeX document (\\documentclass{article}, amsmath, amssymb, theorem/proof environments).',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'tex_simplify',
            label: 'Intuition Summary',
            tooltip: 'Explain the geometric/conceptual meaning plainly',
            prompt:
                'Give an intuitive conceptual explanation of why this result holds, suitable for quick study review.',
            immediateSend: true,
          ),
        ],
      AiContentKind.svgDiagram => const [
          AiSmartToolAction(
            id: 'svg_polish',
            label: 'Refine SVG & Labels',
            tooltip: 'Improve spacing, padding, legends, and legibility',
            prompt:
                'Refine the ```svg diagram above with cleaner margins, legible labels, balanced colors, and a clear legend.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'svg_explain',
            label: 'Annotate Diagram',
            tooltip: 'Summarize components and flow shown in the visual',
            prompt:
                'Provide a concise component-by-component walkthrough of the diagram above.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'svg_doc',
            label: 'Embed in Full Brief',
            tooltip: 'Wrap the diagram into a formatted Docs Pro report',
            prompt:
                'Write a short structured brief embedding this exact SVG diagram alongside key takeaways.',
            immediateSend: true,
          ),
        ],
      AiContentKind.imageVision => const [
          AiSmartToolAction(
            id: 'vis_retouch',
            label: 'Iris Slider Targets',
            tooltip: 'Give concrete Exposure, Contrast, Vibrance, Sharpen deltas',
            prompt:
                'Translate your analysis into concrete Iris Studio adjustment values (Exposure, Highlights, Shadows, Contrast, Saturation, Warmth, Sharpen, Vignette).',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'vis_crop',
            label: 'Framing & Crop Advice',
            tooltip: 'Compare 16:9, 4:5, and 1:1 compositions',
            prompt:
                'Suggest the best aspect ratios (16:9, 4:5, 1:1) and framing improvements for editorial vs social delivery.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'vis_doc',
            label: 'Format Critique Report',
            tooltip: 'Turn this critique into a formatted Docs Pro paper',
            prompt:
                'Format this visual critique into a structured academic/studio report with headings and evaluation table.',
            immediateSend: true,
          ),
        ],
      _ => const [
          AiSmartToolAction(
            id: 'doc_apa',
            label: 'Format APA 7th Citations',
            tooltip: 'Format existing or verified citations cleanly in APA 7th style',
            prompt:
                'Format the draft above in APA 7th style without inventing fake citations, DOIs, or unverified studies (mark any uncited claims with `[Citation needed]`).',
            immediateSend: true,
            switchMode: AiAssistantMode.academic,
          ),
          AiSmartToolAction(
            id: 'doc_polish',
            label: 'Academic Polish',
            tooltip: 'Strengthen flow, transitions, and scholarly precision',
            prompt:
                'Polish the prose above for academic rigor, clear topic sentences, smooth transitions, and concise clarity.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'doc_exec',
            label: 'Executive Summary',
            tooltip: 'Condense into 5 high-impact bullets + action plan',
            prompt:
                'Distill the document above into a sharp 5-bullet executive summary plus concrete next steps.',
            immediateSend: true,
          ),
          AiSmartToolAction(
            id: 'doc_table',
            label: 'Extract Summary Table',
            tooltip: 'Build a structured comparison table of key points',
            prompt:
                'Extract the core points or comparisons from the draft above into a clean GFM pipe table ready for Makaw Sheets.',
            immediateSend: true,
            switchMode: AiAssistantMode.data,
          ),
          AiSmartToolAction(
            id: 'doc_slides',
            label: 'Convert to Slides',
            tooltip: 'Turn this document into a multi-slide presentation',
            prompt:
                'Transform the document above into a well-paced 6-slide presentation (`## Slide 1`..`## Slide 6`) with Speaker Notes.',
            immediateSend: true,
            switchMode: AiAssistantMode.slides,
          ),
        ],
    };
  }
}
