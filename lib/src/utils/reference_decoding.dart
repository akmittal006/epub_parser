/// Percent-decoding for EPUB references, which are not always valid URIs.
///
/// A publisher's href is written by a tool chain, and real books carry properly
/// escaped references (`chapter%201.xhtml`), raw ones (`chapter 1.xhtml`), and
/// references whose `%` is a literal character (`100%_done.xhtml`).
/// `Uri.decodeFull` refuses the whole string when any part of it is malformed,
/// throwing `ArgumentError` for an invalid or truncated escape and
/// `FormatException` for bytes that are not UTF-8, so one bad reference failed
/// the whole book.
///
/// Catching those exceptions and returning the string untouched is not the fix
/// either: it throws away every *valid* escape in the same reference, so
/// `100%_off%20sale.xhtml` would still fail to name `100%_off sale.xhtml`.
///
/// This is the package's one decoding rule; every reference that crosses into
/// file-name space goes through [decodeEpubReferenceComponent].
library;

import 'dart:convert';

/// Decodes the percent escapes in one reference component.
///
/// One left-to-right pass. A run of `%HH` tokens that spells a complete, valid
/// UTF-8 scalar becomes that character; anything else (a malformed escape, a
/// byte that cannot start a scalar, a truncated or overlong sequence) is copied
/// across exactly as written and scanning continues after it. So a reference
/// may be half broken and still resolve on its good half, and a file name may
/// contain a literal per-cent sign.
///
/// Emitted text is never rescanned, which is what makes `%2520` the literal
/// text `%20` rather than a space. `+` is a plus: this is a path, not a form.
String decodeEpubReferenceComponent(String text) {
  if (!text.contains('%')) return text;

  final out = StringBuffer();
  var index = 0;
  while (index < text.length) {
    final lead = _escapedByteAt(text, index);
    if (lead == null) {
      out.writeCharCode(text.codeUnitAt(index));
      index++;
      continue;
    }

    final width = _scalarWidth(lead);
    final bytes = <int>[lead];
    for (var following = 1; following < width; following++) {
      final byte = _escapedByteAt(text, index + 3 * following);
      if (byte == null || byte < 0x80 || byte > 0xBF) break;
      bytes.add(byte);
    }

    String? decoded;
    if (width > 0 && bytes.length == width) {
      try {
        decoded = const Utf8Decoder(allowMalformed: false).convert(bytes);
      } on FormatException {
        // Overlong, a surrogate half, or out of range: keep the literal.
        decoded = null;
      }
    }

    if (decoded == null) {
      // Copy this one token verbatim and carry on: the next escape may be fine.
      out.write(text.substring(index, index + 3));
      index += 3;
      continue;
    }

    out.write(decoded);
    index += 3 * width;
  }
  return out.toString();
}

/// The byte at a `%HH` escape starting at [index], or null when the three
/// characters there are not one.
int? _escapedByteAt(String text, int index) {
  if (index + 2 >= text.length || text.codeUnitAt(index) != 0x25) return null;
  final high = _hexDigit(text.codeUnitAt(index + 1));
  final low = _hexDigit(text.codeUnitAt(index + 2));
  if (high < 0 || low < 0) return null;
  return (high << 4) | low;
}

int _hexDigit(int codeUnit) {
  if (codeUnit >= 0x30 && codeUnit <= 0x39) return codeUnit - 0x30;
  if (codeUnit >= 0x41 && codeUnit <= 0x46) return codeUnit - 0x41 + 10;
  if (codeUnit >= 0x61 && codeUnit <= 0x66) return codeUnit - 0x61 + 10;
  return -1;
}

/// How many bytes a UTF-8 scalar beginning with [lead] occupies, or 0 when it
/// cannot begin one.
int _scalarWidth(int lead) {
  if (lead < 0x80) return 1;
  if (lead >= 0xC2 && lead <= 0xDF) return 2;
  if (lead >= 0xE0 && lead <= 0xEF) return 3;
  if (lead >= 0xF0 && lead <= 0xF4) return 4;
  return 0;
}
