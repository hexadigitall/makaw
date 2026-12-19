import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/data/models/suggestion_item.dart';
import 'package:makaw/features/browser/data/services/suggestion_engine.dart';

void main() {
  group('SuggestionEngine local ranking', () {
    test('local history and shortcuts outrank remote search suggestions', () {
      final results = SuggestionEngine.rank(
        query: 'git',
        history: [
          {
            'url': 'https://github.com/openai/openai',
            'title': 'OpenAI Repository',
            'time': DateTime.now().toIso8601String(),
          },
        ],
        shortcuts: const [('GitLab', 'https://gitlab.com')],
        searchSuggestions: const ['git', 'github', 'gitignore'],
      );

      expect(results.first.source, isNot(SuggestionSource.search));
      final searchIndex =
          results.indexWhere((s) => s.source == SuggestionSource.search);
      expect(
        results.indexWhere((s) => s.source == SuggestionSource.history),
        lessThan(searchIndex),
      );
      expect(
        results.indexWhere((s) => s.source == SuggestionSource.bookmark),
        lessThan(searchIndex),
      );
    });

    test('partial address completes to the full stored URL', () {
      final results = SuggestionEngine.rank(
        query: 'you',
        history: const [],
        shortcuts: const [('YouTube', 'https://youtube.com')],
        searchSuggestions: const ['youtube', 'you tube'],
      );

      expect(results.first.url, 'https://youtube.com');
      expect(results.first.source, SuggestionSource.bookmark);
      expect(
        SuggestionEngine.topNavigationSuggestion(results)?.url,
        'https://youtube.com',
      );
    });

    test('typed URL produces a direct navigate row ahead of search', () {
      final results = SuggestionEngine.rank(
        query: 'example.com/path',
        history: const [],
        shortcuts: const [],
        searchSuggestions: const ['example.com/path'],
      );

      expect(results.first.source, SuggestionSource.navigate);
      expect(results.first.url, 'https://example.com/path');
      expect(results.first.displayTitle, 'https://example.com/path');
      expect(
        SuggestionEngine.topNavigationSuggestion(results)?.source,
        SuggestionSource.navigate,
      );
    });

    test('URL detection rejects plain words and malformed hosts', () {
      expect(SuggestionEngine.looksLikeUrl('example.com/path'), isTrue);
      expect(SuggestionEngine.looksLikeUrl('https://example.com'), isTrue);
      expect(SuggestionEngine.looksLikeUrl('http://localhost:8080'), isTrue);
      expect(SuggestionEngine.looksLikeUrl('localhost:3000'), isTrue);
      expect(SuggestionEngine.looksLikeUrl('file:///tmp/a.html'), isTrue);
      expect(SuggestionEngine.looksLikeUrl('hello'), isFalse);
      expect(SuggestionEngine.looksLikeUrl('hello world.com'), isFalse);
      expect(SuggestionEngine.looksLikeUrl('foo.'), isFalse);
      expect(SuggestionEngine.looksLikeUrl('.com'), isFalse);
      expect(SuggestionEngine.looksLikeUrl(''), isFalse);
    });

    test('resolves schemeless input to https', () {
      expect(
        SuggestionEngine.resolveInputToUrl('example.com'),
        'https://example.com',
      );
      expect(
        SuggestionEngine.resolveInputToUrl('http://example.com'),
        'http://example.com',
      );
      expect(
        SuggestionEngine.resolveInputToUrl('file:///tmp/a'),
        'file:///tmp/a',
      );
    });

    test('empty query shows shortcuts and recent history, not search rows', () {
      final results = SuggestionEngine.rank(
        query: '',
        history: [
          {
            'url': 'https://example.org/a',
            'title': 'Example A',
            'time': DateTime.now().toIso8601String(),
          },
        ],
        shortcuts: const [],
        searchSuggestions: const [],
      );

      expect(results.any((s) => s.source == SuggestionSource.bookmark), isTrue);
      expect(results.any((s) => s.source == SuggestionSource.history), isTrue);
      expect(results.any((s) => s.source == SuggestionSource.search), isFalse);
      expect(results.length, lessThanOrEqualTo(14));
      expect(results.first.url, SuggestionEngine.defaultShortcuts.first.$2);
    });

    test('incognito hides history but keeps shortcuts and open tabs', () {
      final results = SuggestionEngine.rank(
        query: 'you',
        history: const [
          {'url': 'https://youtube.com/watch?v=1', 'title': 'YouTube Watch'},
        ],
        shortcuts: const [('YouTube', 'https://youtube.com')],
        openTabs: const [
          {'url': 'https://youtube.com/feed', 'title': 'YouTube Feed'},
        ],
        isIncognito: true,
        searchSuggestions: const [],
      );

      expect(results.any((s) => s.source == SuggestionSource.history), isFalse);
      expect(
        results.any((s) => s.source == SuggestionSource.bookmark),
        isTrue,
      );
      expect(results.any((s) => s.source == SuggestionSource.openTab), isTrue);
    });

    test('deduplicates a URL across history, shortcuts and open tabs', () {
      final results = SuggestionEngine.rank(
        query: 'example',
        history: const [
          {'url': 'https://example.com/', 'title': 'Example'},
        ],
        shortcuts: const [('Example', 'https://example.com')],
        openTabs: const [
          {'url': 'https://www.example.com', 'title': 'Example Tab'},
        ],
        searchSuggestions: const [],
      );

      final exampleRows = results
          .where((s) => s.url.toLowerCase().contains('example.com'))
          .toList();
      expect(exampleRows.length, 1);
      expect(exampleRows.single.source, SuggestionSource.history);
    });

    test('matches word prefixes in titles', () {
      final results = SuggestionEngine.rank(
        query: 'you',
        history: const [
          {'url': 'https://x.com/channel', 'title': 'My YouTube Channel'},
        ],
        shortcuts: const [],
        searchSuggestions: const [],
      );

      expect(
        results.any((s) => s.title == 'My YouTube Channel'),
        isTrue,
      );
    });

    test('topNavigationSuggestion ignores search rows', () {
      final results = SuggestionEngine.rank(
        query: 'query words',
        history: const [],
        shortcuts: const [],
        searchSuggestions: const ['query words'],
      );

      expect(results.isNotEmpty, isTrue);
      expect(results.first.source, SuggestionSource.search);
      expect(SuggestionEngine.topNavigationSuggestion(results), isNull);
    });

    test('saved logins annotate matching URLs and add credential-only rows', () {
      final results = SuggestionEngine.rank(
        query: 'git',
        history: const [
          {'url': 'https://github.com/login', 'title': 'Sign in to GitHub'},
        ],
        shortcuts: const [],
        searchSuggestions: const ['git'],
        savedLogins: const [
          {'host': 'github.com', 'username': 'octocat'},
          {'host': 'gitlab.com', 'username': 'tanuki'},
        ],
      );

      final gh = results.firstWhere((s) => s.url.contains('github.com'));
      expect(gh.savedUsername, 'octocat');
      expect(gh.displaySubtitle, contains('Saved login'));
      expect(
        results.any((s) => s.source == SuggestionSource.credential),
        isTrue,
      );
      final searchIndex =
          results.indexWhere((s) => s.source == SuggestionSource.search);
      expect(
        results.indexWhere((s) => s.source == SuggestionSource.credential),
        lessThan(searchIndex),
      );
    });

    test('incognito never surfaces saved-login completion', () {
      final results = SuggestionEngine.rank(
        query: 'git',
        history: const [],
        shortcuts: const [],
        searchSuggestions: const [],
        savedLogins: const [
          {'host': 'github.com', 'username': 'octocat'},
        ],
        isIncognito: true,
      );

      expect(
        results.any(
          (s) =>
              s.source == SuggestionSource.credential ||
              s.hasSavedLogin,
        ),
        isFalse,
      );
    });

    test('inline completion returns full local URL for prefix queries', () {
      final results = SuggestionEngine.rank(
        query: 'you',
        history: const [],
        shortcuts: const [('YouTube', 'https://youtube.com')],
        searchSuggestions: const ['youtube'],
      );
      expect(
        SuggestionEngine.inlineCompletionFor('you', results),
        'https://youtube.com',
      );
      expect(
        SuggestionEngine.inlineCompletionFor('youtube.com', results),
        isNull,
      );
      expect(
        SuggestionEngine.inlineCompletionFor('two words', results),
        isNull,
      );
    });

    test('display subtitle and navigation flags reflect source', () {
      final search = SuggestionItem(
        url: 'https://www.google.com/search?q=a',
        title: 'a',
        source: SuggestionSource.search,
        score: 1,
      );
      expect(search.displaySubtitle, 'Google Search');
      expect(search.isNavigation, isFalse);

      final bookmark = SuggestionItem(
        url: 'https://youtube.com',
        title: 'YouTube',
        source: SuggestionSource.bookmark,
        score: 1,
      );
      expect(bookmark.displaySubtitle, 'https://youtube.com');
      expect(bookmark.isNavigation, isTrue);
    });
  });
}
