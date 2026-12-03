import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// The bundled fonts must carry the Turkish letters: read each font's cmap
/// for the code points of g-breve, s-cedilla, dotless i, dotted I (and the
/// capitals/umlauts), so a font swap that drops them fails here.
void main() {
  const letters = [
    0x011F,
    0x011E,
    0x015F,
    0x015E,
    0x0131,
    0x0130,
    0x00E7,
    0x00F6,
    0x00FC
  ];
  const files = [
    'assets/fonts/archivo/Archivo-Variable.ttf',
    'assets/fonts/chakra-petch/ChakraPetch-SemiBold.ttf',
    'assets/fonts/chakra-petch/ChakraPetch-Bold.ttf',
  ];
  for (final f in files) {
    test('$f has the Turkish glyphs', () {
      final cmap = _cmap(File(f).readAsBytesSync());
      for (final cp in letters) {
        expect(cmap.contains(cp), isTrue, reason: 'U+${cp.toRadixString(16)}');
      }
    });
  }
}

/// Code points of the Unicode BMP cmap (format 4 subtable) of a TTF.
Set<int> _cmap(List<int> bytes) {
  final d = ByteData.sublistView(Uint8List.fromList(bytes));
  final n = d.getUint16(4);
  var cmapOff = -1;
  for (var i = 0; i < n; i++) {
    final rec = 12 + i * 16;
    if (String.fromCharCodes(bytes.sublist(rec, rec + 4)) == 'cmap') {
      cmapOff = d.getUint32(rec + 8);
    }
  }
  final subs = d.getUint16(cmapOff + 2);
  final out = <int>{};
  for (var i = 0; i < subs; i++) {
    final off = cmapOff + d.getUint32(cmapOff + 4 + i * 8 + 4);
    if (d.getUint16(off) != 4) continue;
    final segX2 = d.getUint16(off + 6);
    final ends = off + 14;
    final starts = ends + segX2 + 2;
    for (var s = 0; s < segX2 ~/ 2; s++) {
      final end = d.getUint16(ends + s * 2);
      final start = d.getUint16(starts + s * 2);
      for (var c = start; c <= end && c != 0xFFFF; c++) {
        out.add(c);
      }
    }
  }
  return out;
}
