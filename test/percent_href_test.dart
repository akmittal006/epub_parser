import 'package:am_epub_parser/am_epub_parser.dart';
import 'package:test/test.dart';

import 'epub_fixture.dart';

/// EPUB references are not always valid URIs. Real books carry properly
/// escaped hrefs, raw ones, and hrefs whose `%` is a literal character
/// (`100%_done.xhtml`). One such reference used to fail the whole book with
/// `ArgumentError: Invalid URL encoding`; every form must read its chapters,
/// text and table of contents.
void main() {
  group('a literal per-cent sign in a reference', () {
    test('a manifest href and a nav source with a literal % read end to end',
        () async {
      final book = await EpubReader.readBook(buildEpubFixture(
        documents: {
          '100%_done.xhtml': fixtureDocument(
            title: 'Done',
            body: '<h1>All done</h1><p>Every page was read.</p>',
          ),
        },
        spine: ['100%_done.xhtml'],
        navPoints: [const FixtureNavPoint('All done', '100%_done.xhtml')],
      ));

      final chapters = book.Chapters!;
      expect(chapters, hasLength(1));
      expect(chapters.single.ContentFileName, '100%_done.xhtml');
      expect(_textOf(chapters.single), contains('Every page was read.'));

      // The content maps keep the manifest's own text as the key.
      expect(
          book.Content!.Html!['100%_done.xhtml']!.FileName, '100%_done.xhtml');
      _expectToc(book, {'All done': 0});
    });

    test('nav fragments into a literal-% document split it into chapters',
        () async {
      final book = await EpubReader.readBook(buildEpubFixture(
        documents: {
          'Text/50%_off.xhtml': fixtureDocument(
            title: 'Sale',
            body: '<h2 id="one">Part one</h2><p>First body.</p>'
                '<h2 id="two">Part two</h2><p>Second body.</p>',
          ),
        },
        spine: ['Text/50%_off.xhtml'],
        navPoints: [
          const FixtureNavPoint('Part one', 'Text/50%_off.xhtml#one'),
          const FixtureNavPoint('Part two', 'Text/50%_off.xhtml#two'),
        ],
      ));

      final chapters = book.Chapters!;
      expect(
          chapters.map((chapter) => chapter.Title), ['Part one', 'Part two']);
      expect(chapters.map((chapter) => chapter.ContentFileName),
          everyElement('Text/50%_off.xhtml'));
      expect(_textOf(chapters[0]), contains('First body.'));
      expect(_textOf(chapters[1]), contains('Second body.'));
      _expectToc(book, {'Part one': 0, 'Part two': 1});
    });

    test('a bad escape does not cost the valid %20 in the same href', () async {
      final book = await EpubReader.readBook(buildEpubFixture(
        documents: {
          '100%_off%20sale.xhtml': fixtureDocument(
            title: 'Sale',
            body: '<p>Everything must go.</p>',
          ),
        },
        archiveNames: {'100%_off%20sale.xhtml': '100%_off sale.xhtml'},
        spine: ['100%_off%20sale.xhtml'],
        navPoints: [const FixtureNavPoint('Sale', '100%_off%20sale.xhtml')],
      ));

      final chapter = book.Chapters!.single;
      expect(chapter.ContentFileName, '100%_off sale.xhtml');
      expect(_textOf(chapter), contains('Everything must go.'));
      _expectToc(book, {'Sale': 0});
    });

    test('image hrefs with literal, truncated and non-UTF-8 escapes load',
        () async {
      final book = await EpubReader.readBook(buildEpubFixture(
        documents: {
          'chapter.xhtml': fixtureDocument(
            title: 'Pictures',
            body: '<p>Look at these.</p>',
          ),
        },
        images: {
          '50%.png': [1, 2, 3],
          'caf%E9.png': [4, 5],
          'fig%2': [6],
        },
        spine: ['chapter.xhtml'],
        navPoints: [const FixtureNavPoint('Pictures', 'chapter.xhtml')],
      ));

      final images = book.Content!.Images!;
      expect(images['50%.png']!.Content, [1, 2, 3]);
      expect(images['50%.png']!.FileName, '50%.png');
      expect(images['caf%E9.png']!.Content, [4, 5]);
      expect(images['caf%E9.png']!.FileName, 'caf%E9.png');
      expect(images['fig%2']!.Content, [6]);
      expect(images['fig%2']!.FileName, 'fig%2');
    });
  });

  group('escaped and raw references name the same file', () {
    test('a properly escaped href reads the decoded archive entry', () async {
      final book = await EpubReader.readBook(buildEpubFixture(
        documents: {
          'Text/chapter%201.xhtml': fixtureDocument(
            title: 'One',
            body: '<h2 id="start">Chapter 1</h2><p>Escaped body.</p>'
                '<h2 id="end">Chapter 1, part 2</h2><p>Second half.</p>',
          ),
        },
        archiveNames: {'Text/chapter%201.xhtml': 'Text/chapter 1.xhtml'},
        spine: ['Text/chapter%201.xhtml'],
        navPoints: [
          const FixtureNavPoint('Chapter 1', 'Text/chapter%201.xhtml#start'),
          const FixtureNavPoint(
              'Chapter 1, part 2', 'Text/chapter%201.xhtml#end'),
        ],
      ));

      final chapters = book.Chapters!;
      expect(chapters.map((chapter) => chapter.Title),
          ['Chapter 1', 'Chapter 1, part 2']);
      expect(chapters.map((chapter) => chapter.ContentFileName),
          everyElement('Text/chapter 1.xhtml'));
      expect(_textOf(chapters[0]), contains('Escaped body.'));
      expect(_textOf(chapters[1]), contains('Second half.'));
      expect(book.Content!.Html!['Text/chapter%201.xhtml']!.Content,
          contains('Escaped body.'));
      _expectToc(book, {'Chapter 1': 0, 'Chapter 1, part 2': 1});
    });

    test('a raw href with a space reads, and an escaped nav source finds it',
        () async {
      final book = await EpubReader.readBook(buildEpubFixture(
        documents: {
          'Text/chapter 1.xhtml': fixtureDocument(
            title: 'One',
            body: '<p>Raw body.</p>',
          ),
        },
        spine: ['Text/chapter 1.xhtml'],
        navPoints: [
          const FixtureNavPoint('Chapter 1', 'Text/chapter%201.xhtml'),
        ],
      ));

      final chapter = book.Chapters!.single;
      expect(chapter.ContentFileName, 'Text/chapter 1.xhtml');
      expect(_textOf(chapter), contains('Raw body.'));
      _expectToc(book, {'Chapter 1': 0});
    });

    test('an escaped NCX href reads the decoded archive entry', () async {
      final book = await EpubReader.readBook(buildEpubFixture(
        documents: {
          'chapter.xhtml': fixtureDocument(
            title: 'One',
            body: '<p>Body.</p>',
          ),
        },
        ncxHref: 'table%20of%20contents.ncx',
        archiveNames: {
          'table%20of%20contents.ncx': 'table of contents.ncx',
        },
        spine: ['chapter.xhtml'],
        navPoints: [const FixtureNavPoint('Chapter 1', 'chapter.xhtml')],
      ));

      expect(_textOf(book.Chapters!.single), contains('Body.'));
      _expectToc(book, {'Chapter 1': 0});
    });
  });
}

String _textOf(EpubChapter chapter) =>
    chapter.Paragraphs.map((element) => element.text).join('\n');

void _expectToc(EpubBook book, Map<String, int> chapterIndexByLabel) {
  final toc = book.Toc!.toc;
  expect({for (final item in toc) item.label: item.chapterIndex},
      chapterIndexByLabel);
}
