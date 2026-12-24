import 'package:am_epub_parser/src/utils/reference_decoding.dart';
import 'package:test/test.dart';

void main() {
  group('decodeEpubReferenceComponent', () {
    test('leaves a reference without escapes alone', () {
      expect(decodeEpubReferenceComponent('Text/chapter 1.xhtml'),
          'Text/chapter 1.xhtml');
      expect(decodeEpubReferenceComponent(''), '');
    });

    test('decodes valid escapes, upper or lower case', () {
      expect(
          decodeEpubReferenceComponent('chapter%201.xhtml'), 'chapter 1.xhtml');
      expect(decodeEpubReferenceComponent('a%2fb%2Fc'), 'a/b/c');
    });

    test('decodes multi-byte UTF-8 runs', () {
      expect(decodeEpubReferenceComponent('caf%C3%A9.xhtml'), 'café.xhtml');
      expect(decodeEpubReferenceComponent('%E2%82%AC'), '€');
      expect(decodeEpubReferenceComponent('%F0%9F%93%96'), '📖');
    });

    test('keeps a literal per-cent sign that starts no escape', () {
      expect(
          decodeEpubReferenceComponent('100%_done.xhtml'), '100%_done.xhtml');
      expect(decodeEpubReferenceComponent('50%.jpg'), '50%.jpg');
      expect(decodeEpubReferenceComponent('%zz'), '%zz');
      expect(decodeEpubReferenceComponent('%'), '%');
    });

    test('keeps a truncated escape at the end', () {
      expect(decodeEpubReferenceComponent('fig%2'), 'fig%2');
      expect(decodeEpubReferenceComponent('fig%'), 'fig%');
    });

    test('keeps a lone byte that is not UTF-8', () {
      expect(decodeEpubReferenceComponent('caf%E9.xhtml'), 'caf%E9.xhtml');
      expect(decodeEpubReferenceComponent('%80'), '%80');
      expect(decodeEpubReferenceComponent('%FF'), '%FF');
    });

    test('keeps a truncated multi-byte sequence and decodes what follows', () {
      expect(decodeEpubReferenceComponent('%E2%82x%20y'), '%E2%82x y');
      expect(decodeEpubReferenceComponent('%C3%20'), '%C3 ');
    });

    test('keeps overlong forms and surrogate halves literal', () {
      expect(decodeEpubReferenceComponent('%C0%AF'), '%C0%AF');
      expect(decodeEpubReferenceComponent('%E0%80%AF'), '%E0%80%AF');
      expect(decodeEpubReferenceComponent('%ED%A0%80'), '%ED%A0%80');
    });

    test('a bad escape does not cost the valid ones around it', () {
      expect(decodeEpubReferenceComponent('100%_off%20sale.xhtml'),
          '100%_off sale.xhtml');
      expect(decodeEpubReferenceComponent('bad%zz/body%20file.xhtml'),
          'bad%zz/body file.xhtml');
    });

    test('never rescans what it emits', () {
      expect(decodeEpubReferenceComponent('%2520'), '%20');
      expect(decodeEpubReferenceComponent('%25zz'), '%zz');
    });

    test('a plus is a plus', () {
      expect(decodeEpubReferenceComponent('a+b%2Bc.xhtml'), 'a+b+c.xhtml');
    });
  });
}
