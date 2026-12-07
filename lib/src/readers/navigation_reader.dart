import 'dart:async';
import 'dart:convert' as convert;

import 'package:archive/archive.dart';
import 'package:collection/collection.dart';
import 'package:xml/xml.dart' as xml;

import '../schema/navigation/epub_metadata.dart';
import '../schema/navigation/epub_navigation.dart';
import '../schema/navigation/epub_navigation_doc_author.dart';
import '../schema/navigation/epub_navigation_doc_title.dart';
import '../schema/navigation/epub_navigation_head.dart';
import '../schema/navigation/epub_navigation_head_meta.dart';
import '../schema/navigation/epub_navigation_label.dart';
import '../schema/navigation/epub_navigation_list.dart';
import '../schema/navigation/epub_navigation_map.dart';
import '../schema/navigation/epub_navigation_page_list.dart';
import '../schema/navigation/epub_navigation_page_target.dart';
import '../schema/navigation/epub_navigation_page_target_type.dart';
import '../schema/navigation/epub_navigation_point.dart';
import '../schema/navigation/epub_navigation_target.dart';
import '../schema/opf/epub_manifest_item.dart';
import '../schema/opf/epub_package.dart';
import '../utils/enum_from_string.dart';
import '../utils/zip_path_utils.dart';

// ignore: omit_local_variable_types

class NavigationReader {
  static const _ncxNamespace = 'http://www.daisy.org/z3986/2005/ncx/';
  static const _epubOpsNamespace = 'http://www.idpf.org/2007/ops';
  static const _ncxMediaType = 'application/x-dtbncx+xml';

  /// Chooses the single navigation source for [package]:
  ///
  /// 1. The EPUB 3 navigation document (manifest item whose `properties`
  ///    contains the token `nav`) when it provides a TOC `<nav>`.
  /// 2. Otherwise the NCX (referenced by `<spine toc>` or by NCX media type).
  /// 3. Otherwise an empty navigation map — a book without a TOC still opens
  ///    in spine order.
  static Future<EpubNavigation> readNavigation(Archive epubArchive,
      String contentDirectoryPath, EpubPackage package) async {
    final navItem = _findNavManifestItem(package);
    if (navItem != null) {
      final nav = _readNavDocument(
          epubArchive, contentDirectoryPath, package, navItem);
      if (nav != null) return nav;
    }

    final ncxItem = _findNcxManifestItem(package);
    if (ncxItem != null) {
      final ncx = _readNcxDocument(
          epubArchive, contentDirectoryPath, package, ncxItem);
      if (ncx != null) return ncx;
    }

    return _emptyNavigation(package);
  }

  static EpubManifestItem? _findNavManifestItem(EpubPackage package) {
    return package.Manifest?.Items?.firstWhereOrNull((item) {
      final props = item.Properties;
      if (props == null || props.isEmpty) return false;
      return props.trim().split(RegExp(r'\s+')).contains('nav');
    });
  }

  static EpubManifestItem? _findNcxManifestItem(EpubPackage package) {
    final items = package.Manifest?.Items;
    if (items == null) return null;

    final tocId = package.Spine?.TableOfContents;
    if (tocId != null && tocId.isNotEmpty) {
      final byId = items.firstWhereOrNull(
        (item) => item.Id?.toLowerCase() == tocId.toLowerCase(),
      );
      if (byId != null) return byId;
    }

    return items.firstWhereOrNull(
      (item) => item.MediaType?.toLowerCase() == _ncxMediaType,
    );
  }

  static EpubNavigation _emptyNavigation(EpubPackage package) {
    return EpubNavigation()
      ..DocTitle = (EpubNavigationDocTitle()
        ..Titles = List<String>.from(package.Metadata?.Titles ?? const []))
      ..DocAuthors = <EpubNavigationDocAuthor>[]
      ..NavMap = (EpubNavigationMap()..Points = <EpubNavigationPoint>[])
      ..NavLists = <EpubNavigationList>[];
  }

  static ArchiveFile? _findArchiveEntry(
      Archive epubArchive, String contentDirectoryPath, String? href) {
    if (href == null || href.isEmpty) return null;
    final decodedHref = _decodeHref(href);
    final decodedPath =
        ZipPathUtils.combine(contentDirectoryPath, decodedHref)?.toLowerCase();
    final rawPath =
        ZipPathUtils.combine(contentDirectoryPath, href)?.toLowerCase();
    return epubArchive.files.firstWhereOrNull((file) {
      final name = file.name.toLowerCase();
      return name == decodedPath || name == rawPath;
    });
  }

  static String _decodeHref(String href) {
    try {
      return Uri.decodeFull(href);
    } on ArgumentError {
      return href;
    }
  }

  /// Resolves [href] relative to [baseHref] (itself relative to the OPF
  /// directory), keeping the path percent-encoded and preserving fragments.
  static String _resolveHref(String baseHref, String href) {
    final trimmed = href.trim();
    if (trimmed.isEmpty) return '';
    try {
      final base = Uri(scheme: 'epub', host: '', path: '/').resolve(baseHref);
      final resolved = base.resolve(trimmed);
      if (resolved.scheme != 'epub') return trimmed;
      final path = resolved.path.startsWith('/')
          ? resolved.path.substring(1)
          : resolved.path;
      return resolved.hasFragment ? '$path#${resolved.fragment}' : path;
    } on FormatException {
      return trimmed;
    }
  }

  static EpubNavigation? _readNavDocument(
    Archive epubArchive,
    String contentDirectoryPath,
    EpubPackage package,
    EpubManifestItem navItem,
  ) {
    final navEntry =
        _findArchiveEntry(epubArchive, contentDirectoryPath, navItem.Href);
    if (navEntry == null) return null;

    final document =
        xml.XmlDocument.parse(convert.utf8.decode(navEntry.content));
    final tocNav = _findTocNav(document);
    if (tocNav == null) return null;

    final result = _emptyNavigation(package);
    final baseHref = navItem.Href ?? '';
    final olNode = tocNav.children.whereType<xml.XmlElement>().firstWhereOrNull(
          (child) => child.name.local.toLowerCase() == 'ol',
        );
    if (olNode != null) {
      result.NavMap = readNavigationMapV3(olNode, baseHref: baseHref);
    }
    return result;
  }

  static xml.XmlElement? _findTocNav(xml.XmlDocument document) {
    final navElements = document.descendants
        .whereType<xml.XmlElement>()
        .where((e) => e.name.local.toLowerCase() == 'nav')
        .toList();
    if (navElements.isEmpty) return null;

    final byEpubType = navElements.firstWhereOrNull((nav) {
      return _attributeTokens(nav, _isEpubTypeAttribute).contains('toc');
    });
    if (byEpubType != null) return byEpubType;

    final byRole = navElements.firstWhereOrNull((nav) {
      return _attributeTokens(
        nav,
        (attr) => attr.name.local.toLowerCase() == 'role',
      ).contains('doc-toc');
    });
    if (byRole != null) return byRole;

    return navElements.firstWhereOrNull(
      (nav) => !nav.attributes.any(_isEpubTypeAttribute),
    );
  }

  static bool _isEpubTypeAttribute(xml.XmlAttribute attr) {
    if (attr.name.local.toLowerCase() != 'type') return false;
    return attr.name.namespaceUri == _epubOpsNamespace ||
        attr.name.prefix?.toLowerCase() == 'epub';
  }

  static Iterable<String> _attributeTokens(
    xml.XmlElement element,
    bool Function(xml.XmlAttribute) predicate,
  ) {
    return element.attributes
        .where(predicate)
        .expand((attr) => attr.value.trim().toLowerCase().split(RegExp(r'\s+')))
        .where((token) => token.isNotEmpty);
  }

  static bool _isHidden(xml.XmlElement element) {
    return element.attributes.any(
      (attr) => attr.name.local.toLowerCase() == 'hidden',
    );
  }

  static String _normalizeLabel(String raw) {
    return raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static EpubNavigation? _readNcxDocument(
    Archive epubArchive,
    String contentDirectoryPath,
    EpubPackage package,
    EpubManifestItem ncxItem,
  ) {
    final tocFileEntry =
        _findArchiveEntry(epubArchive, contentDirectoryPath, ncxItem.Href);
    if (tocFileEntry == null) return null;

    final containerDocument =
        xml.XmlDocument.parse(convert.utf8.decode(tocFileEntry.content));

    final ncxNode = containerDocument
            .findAllElements('ncx', namespace: _ncxNamespace)
            .firstOrNull ??
        containerDocument.descendants.whereType<xml.XmlElement>().firstWhereOrNull(
              (elem) => elem.name.local.toLowerCase() == 'ncx',
            );
    if (ncxNode == null) {
      throw Exception(
          'EPUB parsing error: TOC file does not contain ncx element.');
    }

    final result = _emptyNavigation(package);
    final baseHref = ncxItem.Href ?? '';

    final headNode = ncxNode
            .findAllElements('head', namespace: _ncxNamespace)
            .firstOrNull ??
        ncxNode.children.whereType<xml.XmlElement>().firstWhereOrNull(
              (elem) => elem.name.local.toLowerCase() == 'head',
            );
    if (headNode != null) {
      result.Head = readNavigationHead(headNode);
    }

    final docTitleNode = ncxNode
            .findElements('docTitle', namespace: _ncxNamespace)
            .firstOrNull ??
        ncxNode.children.whereType<xml.XmlElement>().firstWhereOrNull(
              (elem) => elem.name.local.toLowerCase() == 'doctitle',
            );
    if (docTitleNode != null) {
      result.DocTitle = readNavigationDocTitle(docTitleNode);
    }

    result.DocAuthors = <EpubNavigationDocAuthor>[];
    for (final child in ncxNode.children.whereType<xml.XmlElement>()) {
      if (child.name.local.toLowerCase() == 'docauthor') {
        result.DocAuthors!.add(readNavigationDocAuthor(child));
      }
    }

    final navMapNode = ncxNode
            .findElements('navMap', namespace: _ncxNamespace)
            .firstOrNull ??
        ncxNode.children.whereType<xml.XmlElement>().firstWhereOrNull(
              (elem) => elem.name.local.toLowerCase() == 'navmap',
            );
    if (navMapNode == null) {
      throw Exception(
          'EPUB parsing error: TOC file does not contain navMap element.');
    }

    result.NavMap = readNavigationMap(navMapNode, baseHref: baseHref);

    final pageListNode = ncxNode
            .findElements('pageList', namespace: _ncxNamespace)
            .firstOrNull ??
        ncxNode.children.whereType<xml.XmlElement>().firstWhereOrNull(
              (elem) => elem.name.local.toLowerCase() == 'pagelist',
            );
    if (pageListNode != null) {
      result.PageList = readNavigationPageList(pageListNode, baseHref: baseHref);
    }

    result.NavLists = <EpubNavigationList>[];
    for (final child in ncxNode.children.whereType<xml.XmlElement>()) {
      if (child.name.local.toLowerCase() == 'navlist') {
        result.NavLists!.add(readNavigationList(child, baseHref: baseHref));
      }
    }

    return result;
  }

  static EpubNavigationContent readNavigationContent(
      xml.XmlElement navigationContentNode,
      {String baseHref = ''}) {
    var result = EpubNavigationContent();
    navigationContentNode.attributes
        .forEach((xml.XmlAttribute navigationContentNodeAttribute) {
      var attributeValue = navigationContentNodeAttribute.value;
      switch (navigationContentNodeAttribute.name.local.toLowerCase()) {
        case 'id':
          result.Id = attributeValue;
          break;
        case 'src':
          result.Source = _resolveHref(baseHref, attributeValue);
          break;
      }
    });
    if (result.Source == null || result.Source!.isEmpty) {
      throw Exception(
          'Incorrect EPUB navigation content: content source is missing.');
    }

    return result;
  }

  static EpubNavigationContent? readNavigationContentV3(
      xml.XmlElement navigationContentNode,
      {String baseHref = ''}) {
    var result = EpubNavigationContent();
    navigationContentNode.attributes
        .forEach((xml.XmlAttribute navigationContentNodeAttribute) {
      var attributeValue = navigationContentNodeAttribute.value;
      switch (navigationContentNodeAttribute.name.local.toLowerCase()) {
        case 'id':
          result.Id = attributeValue;
          break;
        case 'href':
          result.Source = _resolveHref(baseHref, attributeValue);
          break;
      }
    });
    if (result.Source == null || result.Source!.isEmpty) {
      return null;
    }
    return result;
  }

  static EpubNavigationDocAuthor readNavigationDocAuthor(
      xml.XmlElement docAuthorNode) {
    var result = EpubNavigationDocAuthor();
    result.Authors = <String>[];
    docAuthorNode.children
        .whereType<xml.XmlElement>()
        .forEach((xml.XmlElement textNode) {
      if (textNode.name.local.toLowerCase() == 'text') {
        result.Authors!.add(textNode.innerText);
      }
    });
    return result;
  }

  static EpubNavigationDocTitle readNavigationDocTitle(
      xml.XmlElement docTitleNode) {
    var result = EpubNavigationDocTitle();
    result.Titles = <String>[];
    docTitleNode.children
        .whereType<xml.XmlElement>()
        .forEach((xml.XmlElement textNode) {
      if (textNode.name.local.toLowerCase() == 'text') {
        result.Titles!.add(textNode.innerText);
      }
    });
    return result;
  }

  static EpubNavigationHead readNavigationHead(xml.XmlElement headNode) {
    var result = EpubNavigationHead();
    result.Metadata = <EpubNavigationHeadMeta>[];

    headNode.children
        .whereType<xml.XmlElement>()
        .forEach((xml.XmlElement metaNode) {
      if (metaNode.name.local.toLowerCase() == 'meta') {
        var meta = EpubNavigationHeadMeta();
        metaNode.attributes.forEach((xml.XmlAttribute metaNodeAttribute) {
          var attributeValue = metaNodeAttribute.value;
          switch (metaNodeAttribute.name.local.toLowerCase()) {
            case 'name':
              meta.Name = attributeValue;
              break;
            case 'content':
              meta.Content = attributeValue;
              break;
            case 'scheme':
              meta.Scheme = attributeValue;
              break;
          }
        });

        if (meta.Name == null || meta.Name!.isEmpty) {
          throw Exception(
              'Incorrect EPUB navigation meta: meta name is missing.');
        }
        if (meta.Content == null) {
          throw Exception(
              'Incorrect EPUB navigation meta: meta content is missing.');
        }

        result.Metadata!.add(meta);
      }
    });
    return result;
  }

  static EpubNavigationLabel readNavigationLabel(
      xml.XmlElement navigationLabelNode) {
    var result = EpubNavigationLabel();

    var navigationLabelTextNode = navigationLabelNode
        .findElements('text', namespace: navigationLabelNode.name.namespaceUri)
        .firstWhereOrNull((xml.XmlElement? elem) => elem != null);
    if (navigationLabelTextNode == null) {
      throw Exception(
          'Incorrect EPUB navigation label: label text element is missing.');
    }

    result.Text = navigationLabelTextNode.innerText;

    return result;
  }

  static EpubNavigationLabel readNavigationLabelV3(
      xml.XmlElement navigationLabelNode) {
    var result = EpubNavigationLabel();
    result.Text = _normalizeLabel(navigationLabelNode.innerText);
    return result;
  }

  static EpubNavigationList readNavigationList(
      xml.XmlElement navigationListNode,
      {String baseHref = ''}) {
    var result = EpubNavigationList();
    result.NavigationLabels = <EpubNavigationLabel>[];
    result.NavigationTargets = <EpubNavigationTarget>[];
    navigationListNode.attributes
        .forEach((xml.XmlAttribute navigationListNodeAttribute) {
      var attributeValue = navigationListNodeAttribute.value;
      switch (navigationListNodeAttribute.name.local.toLowerCase()) {
        case 'id':
          result.Id = attributeValue;
          break;
        case 'class':
          result.Class = attributeValue;
          break;
      }
    });
    navigationListNode.children
        .whereType<xml.XmlElement>()
        .forEach((xml.XmlElement navigationListChildNode) {
      switch (navigationListChildNode.name.local.toLowerCase()) {
        case 'navlabel':
          var navigationLabel = readNavigationLabel(navigationListChildNode);
          result.NavigationLabels!.add(navigationLabel);
          break;
        case 'navtarget':
          var navigationTarget = readNavigationTarget(navigationListChildNode,
              baseHref: baseHref);
          result.NavigationTargets!.add(navigationTarget);
          break;
      }
    });
    if (result.NavigationLabels!.isEmpty) {
      throw Exception(
          'Incorrect EPUB navigation page target: at least one navLabel element is required.');
    }
    return result;
  }

  static EpubNavigationMap readNavigationMap(xml.XmlElement navigationMapNode,
      {String baseHref = ''}) {
    var result = EpubNavigationMap();
    result.Points = <EpubNavigationPoint>[];
    navigationMapNode.children
        .whereType<xml.XmlElement>()
        .forEach((xml.XmlElement navigationPointNode) {
      if (navigationPointNode.name.local.toLowerCase() == 'navpoint') {
        var navigationPoint =
            readNavigationPoint(navigationPointNode, baseHref: baseHref);
        result.Points!.add(navigationPoint);
      }
    });
    return result;
  }

  static EpubNavigationMap readNavigationMapV3(xml.XmlElement navigationMapNode,
      {String baseHref = ''}) {
    var result = EpubNavigationMap();
    result.Points = <EpubNavigationPoint>[];
    if (_isHidden(navigationMapNode)) {
      return result;
    }
    navigationMapNode.children
        .whereType<xml.XmlElement>()
        .forEach((xml.XmlElement navigationPointNode) {
      if (navigationPointNode.name.local.toLowerCase() == 'li' &&
          !_isHidden(navigationPointNode)) {
        var navigationPoint =
            readNavigationPointV3(navigationPointNode, baseHref: baseHref);
        if (navigationPoint != null) {
          result.Points!.add(navigationPoint);
        }
      }
    });
    return result;
  }

  static EpubNavigationPageList readNavigationPageList(
      xml.XmlElement navigationPageListNode,
      {String baseHref = ''}) {
    var result = EpubNavigationPageList();
    result.Targets = <EpubNavigationPageTarget>[];
    navigationPageListNode.children
        .whereType<xml.XmlElement>()
        .forEach((xml.XmlElement pageTargetNode) {
      if (pageTargetNode.name.local == 'pageTarget') {
        var pageTarget =
            readNavigationPageTarget(pageTargetNode, baseHref: baseHref);
        result.Targets!.add(pageTarget);
      }
    });

    return result;
  }

  static EpubNavigationPageTarget readNavigationPageTarget(
      xml.XmlElement navigationPageTargetNode,
      {String baseHref = ''}) {
    var result = EpubNavigationPageTarget();
    result.NavigationLabels = <EpubNavigationLabel>[];
    navigationPageTargetNode.attributes
        .forEach((xml.XmlAttribute navigationPageTargetNodeAttribute) {
      var attributeValue = navigationPageTargetNodeAttribute.value;
      switch (navigationPageTargetNodeAttribute.name.local.toLowerCase()) {
        case 'id':
          result.Id = attributeValue;
          break;
        case 'value':
          result.Value = attributeValue;
          break;
        case 'type':
          var converter = EnumFromString<EpubNavigationPageTargetType>(
              EpubNavigationPageTargetType.values);
          var type = converter.get(attributeValue);
          result.Type = type;
          break;
        case 'class':
          result.Class = attributeValue;
          break;
        case 'playorder':
          result.PlayOrder = attributeValue;
          break;
      }
    });
    if (result.Type == EpubNavigationPageTargetType.UNDEFINED) {
      throw Exception(
          'Incorrect EPUB navigation page target: page target type is missing.');
    }

    navigationPageTargetNode.children
        .whereType<xml.XmlElement>()
        .forEach((xml.XmlElement navigationPageTargetChildNode) {
      switch (navigationPageTargetChildNode.name.local.toLowerCase()) {
        case 'navlabel':
          var navigationLabel =
              readNavigationLabel(navigationPageTargetChildNode);
          result.NavigationLabels!.add(navigationLabel);
          break;
        case 'content':
          var content = readNavigationContent(navigationPageTargetChildNode,
              baseHref: baseHref);
          result.Content = content;
          break;
      }
    });
    if (result.NavigationLabels!.isEmpty) {
      throw Exception(
          'Incorrect EPUB navigation page target: at least one navLabel element is required.');
    }

    return result;
  }

  static EpubNavigationPoint readNavigationPoint(
      xml.XmlElement navigationPointNode,
      {String baseHref = ''}) {
    var result = EpubNavigationPoint();
    navigationPointNode.attributes
        .forEach((xml.XmlAttribute navigationPointNodeAttribute) {
      var attributeValue = navigationPointNodeAttribute.value;
      switch (navigationPointNodeAttribute.name.local.toLowerCase()) {
        case 'id':
          result.Id = attributeValue;
          break;
        case 'class':
          result.Class = attributeValue;
          break;
        case 'playorder':
          result.PlayOrder = attributeValue;
          break;
      }
    });
    if (result.Id == null || result.Id!.isEmpty) {
      throw Exception('Incorrect EPUB navigation point: point ID is missing.');
    }

    result.NavigationLabels = <EpubNavigationLabel>[];
    result.ChildNavigationPoints = <EpubNavigationPoint>[];
    navigationPointNode.children
        .whereType<xml.XmlElement>()
        .forEach((xml.XmlElement navigationPointChildNode) {
      switch (navigationPointChildNode.name.local.toLowerCase()) {
        case 'navlabel':
          var navigationLabel = readNavigationLabel(navigationPointChildNode);
          result.NavigationLabels!.add(navigationLabel);
          break;
        case 'content':
          var content = readNavigationContent(navigationPointChildNode,
              baseHref: baseHref);
          result.Content = content;
          break;
        case 'navpoint':
          var childNavigationPoint =
              readNavigationPoint(navigationPointChildNode, baseHref: baseHref);
          result.ChildNavigationPoints!.add(childNavigationPoint);
          break;
      }
    });

    if (result.NavigationLabels!.isEmpty) {
      throw Exception(
          'EPUB parsing error: navigation point ${result.Id} should contain at least one navigation label.');
    }
    if (result.Content == null) {
      throw Exception(
          'EPUB parsing error: navigation point ${result.Id} should contain content.');
    }

    return result;
  }

  static EpubNavigationPoint? readNavigationPointV3(
      xml.XmlElement navigationPointNode,
      {String baseHref = ''}) {
    var result = EpubNavigationPoint();
    result.NavigationLabels = <EpubNavigationLabel>[];
    result.ChildNavigationPoints = <EpubNavigationPoint>[];

    for (final child in navigationPointNode.children.whereType<xml.XmlElement>()) {
      switch (child.name.local.toLowerCase()) {
        case 'a':
          if (result.NavigationLabels!.isEmpty) {
            final label = readNavigationLabelV3(child);
            if (label.Text != null && label.Text!.isNotEmpty) {
              result.NavigationLabels!.add(label);
            }
            result.Content =
                readNavigationContentV3(child, baseHref: baseHref);
          }
          break;
        case 'span':
          if (result.NavigationLabels!.isEmpty) {
            final label = readNavigationLabelV3(child);
            if (label.Text != null && label.Text!.isNotEmpty) {
              result.NavigationLabels!.add(label);
            }
          }
          break;
        case 'ol':
          result.ChildNavigationPoints!.addAll(
            readNavigationMapV3(child, baseHref: baseHref).Points!,
          );
          break;
      }
    }

    if (result.Content == null &&
        result.NavigationLabels!.isEmpty &&
        result.ChildNavigationPoints!.isEmpty) {
      return null;
    }

    return result;
  }

  static EpubNavigationTarget readNavigationTarget(
      xml.XmlElement navigationTargetNode,
      {String baseHref = ''}) {
    var result = EpubNavigationTarget();
    result.NavigationLabels = <EpubNavigationLabel>[];
    navigationTargetNode.attributes
        .forEach((xml.XmlAttribute navigationPageTargetNodeAttribute) {
      var attributeValue = navigationPageTargetNodeAttribute.value;
      switch (navigationPageTargetNodeAttribute.name.local.toLowerCase()) {
        case 'id':
          result.Id = attributeValue;
          break;
        case 'value':
          result.Value = attributeValue;
          break;
        case 'class':
          result.Class = attributeValue;
          break;
        case 'playorder':
          result.PlayOrder = attributeValue;
          break;
      }
    });
    if (result.Id == null || result.Id!.isEmpty) {
      throw Exception(
          'Incorrect EPUB navigation target: navigation target ID is missing.');
    }

    navigationTargetNode.children
        .whereType<xml.XmlElement>()
        .forEach((xml.XmlElement navigationTargetChildNode) {
      switch (navigationTargetChildNode.name.local.toLowerCase()) {
        case 'navlabel':
          var navigationLabel = readNavigationLabel(navigationTargetChildNode);
          result.NavigationLabels!.add(navigationLabel);
          break;
        case 'content':
          var content = readNavigationContent(navigationTargetChildNode,
              baseHref: baseHref);
          result.Content = content;
          break;
      }
    });
    if (result.NavigationLabels!.isEmpty) {
      throw Exception(
          'Incorrect EPUB navigation target: at least one navLabel element is required.');
    }

    return result;
  }
}
