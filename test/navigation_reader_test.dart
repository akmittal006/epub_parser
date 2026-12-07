import 'package:am_epub_parser/am_epub_parser.dart';
import 'package:archive/archive.dart';
import 'package:test/test.dart';

import 'epub_fixture.dart';

/// Builds an in-memory EPUB archive with full control over version, nav
/// document, NCX, spine `toc` attribute, and OPF location.
List<int> _buildCustomEpub({
  String version = '3.0',
  String opfDir = 'OEBPS',
  required Map<String, String> documents,
  required List<String> spine,
  String? navHref,
  String navProperties = 'nav',
  String? navContent,
  String? ncxHref,
  String? ncxContent,
  String? spineTocAttr,
  bool includeContainer = true,
  bool includeOpf = true,
  List<String> extraSpineIdRefs = const [],
}) {
  final manifest = StringBuffer();
  if (navHref != null) {
    manifest.write('<item id="nav" href="$navHref" '
        'media-type="application/xhtml+xml" properties="$navProperties"/>');
  }
  if (ncxHref != null) {
    manifest.write('<item id="ncx" href="$ncxHref" '
        'media-type="application/x-dtbncx+xml"/>');
  }

  final idsByHref = <String, String>{};
  var index = 0;
  for (final href in documents.keys) {
    final id = 'doc${index++}';
    idsByHref[href] = id;
    manifest.write('<item id="$id" href="$href" '
        'media-type="application/xhtml+xml"/>');
  }

  final spineItems = StringBuffer();
  for (final href in spine) {
    spineItems.write('<itemref idref="${idsByHref[href]}"/>');
  }
  for (final idRef in extraSpineIdRefs) {
    spineItems.write('<itemref idref="$idRef"/>');
  }

  final tocAttr = spineTocAttr != null ? ' toc="$spineTocAttr"' : '';
  final opfPath = opfDir.isEmpty ? 'content.opf' : '$opfDir/content.opf';
  String joinPath(String href) => opfDir.isEmpty ? href : '$opfDir/$href';

  final archive = Archive()
    ..addFile(ArchiveFile.string('mimetype', 'application/epub+zip'));

  if (includeContainer) {
    archive.addFile(ArchiveFile.string(
      'META-INF/container.xml',
      '<?xml version="1.0"?><container version="1.0" '
      'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
      '<rootfiles><rootfile full-path="$opfPath" '
      'media-type="application/oebps-package+xml"/></rootfiles></container>',
    ));
  }

  if (includeOpf) {
    archive.addFile(ArchiveFile.string(
      opfPath,
      '<?xml version="1.0" encoding="utf-8"?>'
      '<package xmlns="http://www.idpf.org/2007/opf" version="$version" '
      'unique-identifier="id">'
      '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
      '<dc:identifier id="id">test-book</dc:identifier>'
      '<dc:title>Test Book</dc:title>'
      '<dc:language>en</dc:language>'
      '<dc:creator>Test Author</dc:creator>'
      '</metadata>'
      '<manifest>$manifest</manifest>'
      '<spine$tocAttr>$spineItems</spine>'
      '</package>',
    ));
  }

  if (navHref != null && navContent != null) {
    archive.addFile(ArchiveFile.string(joinPath(navHref), navContent));
  }
  if (ncxHref != null && ncxContent != null) {
    archive.addFile(ArchiveFile.string(joinPath(ncxHref), ncxContent));
  }
  documents.forEach((href, html) {
    archive.addFile(ArchiveFile.string(joinPath(href), html));
  });

  return ZipEncoder().encode(archive)!;
}

String _navDoc(String body) => '<?xml version="1.0" encoding="utf-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops">'
    '<head><title>Navigation</title></head>'
    '<body>$body</body></html>';

String _ncxDoc(List<FixtureNavPoint> points) {
  final buffer = StringBuffer();
  for (var i = 0; i < points.length; i++) {
    buffer.write('<navPoint id="np$i" playOrder="${i + 1}">'
        '<navLabel><text>${points[i].label}</text></navLabel>'
        '<content src="${points[i].source}"/>'
        '</navPoint>');
  }
  return '<?xml version="1.0" encoding="utf-8"?>'
      '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">'
      '<head><meta name="dtb:uid" content="test-book"/></head>'
      '<docTitle><text>Test Book</text></docTitle>'
      '<navMap>$buffer</navMap></ncx>';
}

void main() {
  group('Navigation source selection', () {
    test('EPUB 3 with nav document and no NCX reads TOC from nav', () async {
      final bytes = _buildCustomEpub(
        version: '3.0',
        documents: {
          'ch1.xhtml': fixtureDocument(title: 'Ch 1', body: '<p>One.</p>'),
          'ch2.xhtml': fixtureDocument(title: 'Ch 2', body: '<p>Two.</p>'),
        },
        spine: ['ch1.xhtml', 'ch2.xhtml'],
        navHref: 'nav.xhtml',
        navProperties: 'nav scripted',
        navContent: _navDoc(
          '<nav epub:type="landmarks">'
          '<ol><li><a epub:type="bodymatter" href="ch1.xhtml">Start</a></li></ol>'
          '</nav>'
          '<nav epub:type="toc">'
          '<h1>Contents</h1>'
          '<ol>'
          '<li><a href="ch1.xhtml">Chapter One</a></li>'
          '<li><a href="ch2.xhtml">Chapter Two</a></li>'
          '</ol>'
          '</nav>',
        ),
      );

      final book = await EpubReader.readBook(bytes);

      expect(book.Chapters, hasLength(2));
      expect(book.Toc!.toc.map((t) => t.label), ['Chapter One', 'Chapter Two']);
      expect(book.Toc!.toc.map((t) => t.chapterIndex), [0, 1]);
    });

    test('EPUB 3 with both nav document and NCX prefers nav over NCX',
        () async {
      final bytes = _buildCustomEpub(
        version: '3.0',
        documents: {
          'ch1.xhtml': fixtureDocument(title: 'Ch 1', body: '<p>One.</p>'),
          'ch2.xhtml': fixtureDocument(title: 'Ch 2', body: '<p>Two.</p>'),
        },
        spine: ['ch1.xhtml', 'ch2.xhtml'],
        navHref: 'nav.xhtml',
        navContent: _navDoc(
          '<nav epub:type="toc"><ol>'
          '<li><a href="ch1.xhtml">From Nav 1</a></li>'
          '<li><a href="ch2.xhtml">From Nav 2</a></li>'
          '</ol></nav>',
        ),
        ncxHref: 'toc.ncx',
        spineTocAttr: 'ncx',
        ncxContent: _ncxDoc([
          const FixtureNavPoint('From NCX 1', 'ch1.xhtml'),
          const FixtureNavPoint('From NCX 2', 'ch2.xhtml'),
        ]),
      );

      final book = await EpubReader.readBook(bytes);

      expect(book.Toc!.toc.map((t) => t.label), ['From Nav 1', 'From Nav 2']);
      expect(book.Toc!.toc.map((t) => t.chapterIndex), [0, 1]);
    });

    test('EPUB 3 with only an NCX reads TOC from NCX', () async {
      final bytes = _buildCustomEpub(
        version: '3.0',
        documents: {
          'ch1.xhtml': fixtureDocument(title: 'Ch 1', body: '<p>One.</p>'),
          'ch2.xhtml': fixtureDocument(title: 'Ch 2', body: '<p>Two.</p>'),
        },
        spine: ['ch1.xhtml', 'ch2.xhtml'],
        ncxHref: 'toc.ncx',
        spineTocAttr: 'ncx',
        ncxContent: _ncxDoc([
          const FixtureNavPoint('NCX One', 'ch1.xhtml'),
          const FixtureNavPoint('NCX Two', 'ch2.xhtml'),
        ]),
      );

      final book = await EpubReader.readBook(bytes);

      expect(book.Toc!.toc.map((t) => t.label), ['NCX One', 'NCX Two']);
      expect(book.Toc!.toc.map((t) => t.chapterIndex), [0, 1]);
    });

    test('EPUB 3 with landmarks-only nav falls back to NCX', () async {
      final bytes = _buildCustomEpub(
        version: '3.0',
        documents: {
          'ch1.xhtml': fixtureDocument(title: 'Ch 1', body: '<p>One.</p>'),
          'ch2.xhtml': fixtureDocument(title: 'Ch 2', body: '<p>Two.</p>'),
        },
        spine: ['ch1.xhtml', 'ch2.xhtml'],
        navHref: 'nav.xhtml',
        navContent: _navDoc(
          '<nav epub:type="landmarks"><ol>'
          '<li><a epub:type="bodymatter" href="ch2.xhtml">Body</a></li>'
          '</ol></nav>',
        ),
        ncxHref: 'toc.ncx',
        spineTocAttr: 'ncx',
        ncxContent: _ncxDoc([
          const FixtureNavPoint('Opening', 'ch1.xhtml'),
          const FixtureNavPoint('Body Chapter', 'ch2.xhtml'),
        ]),
      );

      final book = await EpubReader.readBook(bytes);

      expect(book.Toc!.toc.map((t) => t.label), ['Opening', 'Body Chapter']);
    });

    test('EPUB 2 with NCX reads TOC from NCX', () async {
      final bytes = _buildCustomEpub(
        version: '2.0',
        documents: {
          'ch1.xhtml': fixtureDocument(title: 'Ch 1', body: '<p>One.</p>'),
          'ch2.xhtml': fixtureDocument(title: 'Ch 2', body: '<p>Two.</p>'),
        },
        spine: ['ch1.xhtml', 'ch2.xhtml'],
        ncxHref: 'toc.ncx',
        spineTocAttr: 'ncx',
        ncxContent: _ncxDoc([
          const FixtureNavPoint('EPUB 2 First', 'ch1.xhtml'),
          const FixtureNavPoint('EPUB 2 Second', 'ch2.xhtml'),
        ]),
      );

      final book = await EpubReader.readBook(bytes);

      expect(book.Chapters, hasLength(2));
      expect(
        book.Toc!.toc.map((t) => t.label),
        ['EPUB 2 First', 'EPUB 2 Second'],
      );
      expect(book.Toc!.toc.map((t) => t.chapterIndex), [0, 1]);
    });

    test('book with no TOC opens with empty contents and keeps spine order',
        () async {
      final bytes = _buildCustomEpub(
        version: '3.0',
        documents: {
          'second.xhtml': fixtureDocument(title: 'Second', body: '<p>B.</p>'),
          'first.xhtml': fixtureDocument(title: 'First', body: '<p>A.</p>'),
          'third.xhtml': fixtureDocument(title: 'Third', body: '<p>C.</p>'),
        },
        spine: ['first.xhtml', 'second.xhtml', 'third.xhtml'],
      );

      final book = await EpubReader.readBook(bytes);

      expect(book.Toc!.toc, isEmpty);
      expect(
        book.Chapters!.map((c) => c.ContentFileName),
        ['first.xhtml', 'second.xhtml', 'third.xhtml'],
      );
    });

    test('dangling spine toc attribute with no NCX still opens', () async {
      final bytes = _buildCustomEpub(
        version: '3.0',
        documents: {
          'ch1.xhtml': fixtureDocument(title: 'Ch 1', body: '<p>One.</p>'),
        },
        spine: ['ch1.xhtml'],
        spineTocAttr: 'missing-ncx',
      );

      final book = await EpubReader.readBook(bytes);

      expect(book.Toc!.toc, isEmpty);
      expect(book.Chapters!.map((c) => c.ContentFileName), ['ch1.xhtml']);
    });
  });

  group('EPUB 3 nav structure and paths', () {
    test('parses nested <ol> levels, <span> headings, and skips hidden entries',
        () async {
      final bytes = _buildCustomEpub(
        version: '3.0',
        documents: {
          'p1.xhtml': fixtureDocument(title: 'P1', body: '<p>Part 1.</p>'),
          'c1.xhtml': fixtureDocument(title: 'C1', body: '<p>Ch 1.</p>'),
          'c2.xhtml': fixtureDocument(title: 'C2', body: '<p>Ch 2.</p>'),
          'c3.xhtml': fixtureDocument(title: 'C3', body: '<p>Ch 3.</p>'),
          'secret.xhtml': fixtureDocument(title: 'S', body: '<p>Hidden.</p>'),
        },
        spine: ['p1.xhtml', 'c1.xhtml', 'c2.xhtml', 'c3.xhtml', 'secret.xhtml'],
        navHref: 'nav.xhtml',
        navContent: _navDoc(
          '<nav epub:type="toc"><ol>'
          '<li>'
          '  <a href="p1.xhtml">Part 1</a>'
          '  <ol>'
          '    <li><a href="c1.xhtml">  Chapter\n 1  </a></li>'
          '    <li hidden=""><a href="secret.xhtml">Hidden Item</a></li>'
          '  </ol>'
          '</li>'
          '<li>'
          '  <span>Part 2</span>'
          '  <ol>'
          '    <li><a href="c2.xhtml">Chapter 2</a></li>'
          '  </ol>'
          '  <ol hidden="hidden">'
          '    <li><a href="secret.xhtml">Hidden Group</a></li>'
          '  </ol>'
          '</li>'
          '<li><a href="c3.xhtml">Epilogue</a></li>'
          '</ol></nav>',
        ),
      );

      final book = await EpubReader.readBook(bytes);

      expect(book.Toc!.toc.map((t) => t.label), [
        'Part 1',
        '  Chapter 1',
        '  Chapter 2',
        'Epilogue',
      ]);
      expect(book.Toc!.toc.map((t) => t.chapterIndex), [0, 1, 2, 3]);

      final topPoints = book.Schema!.Navigation!.NavMap!.Points!;
      expect(topPoints, hasLength(3));
      expect(topPoints[0].NavigationLabels!.single.Text, 'Part 1');
      expect(topPoints[0].ChildNavigationPoints, hasLength(1));
      expect(topPoints[1].NavigationLabels!.single.Text, 'Part 2');
      expect(topPoints[1].Content, isNull);
      expect(topPoints[1].ChildNavigationPoints, hasLength(1));
      expect(topPoints[2].NavigationLabels!.single.Text, 'Epilogue');
    });

    test('resolves fragments and relative paths from a nav document in a subfolder',
        () async {
      final bytes = _buildCustomEpub(
        version: '3.0',
        documents: {
          'chapters/combined.xhtml': fixtureDocument(
            title: 'Combined',
            body: '<section id="s1"><h1>Alpha</h1><p>First section.</p></section>'
                '<section id="s2"><h1>Beta</h1><p>Second section.</p></section>',
          ),
          'nav/appendix.xhtml': fixtureDocument(
            title: 'Appendix',
            body: '<p id="notes">End notes.</p>',
          ),
        },
        spine: ['chapters/combined.xhtml', 'nav/appendix.xhtml'],
        navHref: 'nav/toc.xhtml',
        navContent: _navDoc(
          '<nav role="doc-toc"><ol>'
          '<li><a href="../chapters/combined.xhtml#s1">Alpha</a></li>'
          '<li><a href="../chapters/combined.xhtml#s2">Beta</a></li>'
          '<li><a href="./appendix.xhtml#notes">Appendix</a></li>'
          '</ol></nav>',
        ),
      );

      final book = await EpubReader.readBook(bytes);

      // The multi-fragment chapter splits cleanly into Alpha and Beta,
      // followed by Appendix from the nav document's own subfolder.
      expect(book.Chapters!.map((c) => c.Title), ['Alpha', 'Beta', 'Appendix']);
      expect(book.Toc!.toc.map((t) => t.label), ['Alpha', 'Beta', 'Appendix']);
      expect(book.Toc!.toc.map((t) => t.chapterIndex), [0, 1, 2]);
    });
  });

  group('Broken books still throw', () {
    test('missing OPF throws', () async {
      final bytes = _buildCustomEpub(
        includeOpf: false,
        documents: {'ch1.xhtml': fixtureDocument(title: 'Ch 1', body: '<p>A</p>')},
        spine: ['ch1.xhtml'],
      );

      await expectLater(EpubReader.readBook(bytes), throwsException);
    });

    test('missing container.xml throws', () async {
      final bytes = _buildCustomEpub(
        includeContainer: false,
        documents: {'ch1.xhtml': fixtureDocument(title: 'Ch 1', body: '<p>A</p>')},
        spine: ['ch1.xhtml'],
      );

      await expectLater(EpubReader.readBook(bytes), throwsException);
    });

    test('unreadable spine referencing unknown manifest item throws', () async {
      final bytes = _buildCustomEpub(
        documents: {'ch1.xhtml': fixtureDocument(title: 'Ch 1', body: '<p>A</p>')},
        spine: ['ch1.xhtml'],
        extraSpineIdRefs: ['does-not-exist'],
      );

      await expectLater(EpubReader.readBook(bytes), throwsA(anything));
    });

    test('unreadable spine whose XHTML entry is missing from archive throws',
        () async {
      final archive = Archive()
        ..addFile(ArchiveFile.string('mimetype', 'application/epub+zip'))
        ..addFile(ArchiveFile.string(
          'META-INF/container.xml',
          '<?xml version="1.0"?><container version="1.0" '
          'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
          '<rootfiles><rootfile full-path="OEBPS/content.opf" '
          'media-type="application/oebps-package+xml"/></rootfiles></container>',
        ))
        ..addFile(ArchiveFile.string(
          'OEBPS/content.opf',
          '<?xml version="1.0" encoding="utf-8"?>'
          '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" '
          'unique-identifier="id">'
          '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '<dc:identifier id="id">broken</dc:identifier>'
          '<dc:title>Broken</dc:title>'
          '<dc:language>en</dc:language>'
          '</metadata>'
          '<manifest>'
          '<item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
          '</manifest>'
          '<spine><itemref idref="ch1"/></spine>'
          '</package>',
        ));

      final bytes = ZipEncoder().encode(archive)!;
      await expectLater(EpubReader.readBook(bytes), throwsException);
    });
  });
}
