import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_cap/metadata/jpeg/jpeg_pick_flags.dart';
import 'package:quick_cap/metadata/jpeg/jpeg_segments.dart';

Uint8List _minimalJpegWithXmp(String xmpBody) {
  final xmpXml = utf8.encode(
    "<?xpacket begin='' id='W5M0MpCehiHzreSzNTczkc9d'?>"
    "<x:xmpmeta xmlns:x='adobe:ns:meta/'>"
    "<rdf:RDF xmlns:rdf='http://www.w3.org/1999/02/22-rdf-syntax-ns#'>"
    "$xmpBody"
    '</rdf:RDF></x:xmpmeta><?xpacket end=\'w\'?>',
  );
  final xmpPayload = <int>[
    ...utf8.encode(JpegSegments.xmpNamespace),
    ...xmpXml,
  ];
  final xmpSeg = JpegSegments.buildSegment(JpegSegments.app1, xmpPayload);

  // Minimal grayscale JPEG: SOI + XMP + SOF0 + SOS + a few bytes + EOI
  final sof = JpegSegments.buildSegment(0xC0, [
    8, // precision
    0, 1, // height
    0, 1, // width
    1, // components
    1, 0x11, 0, // id, sampling, quant
  ]);
  final sos = Uint8List.fromList([
    0xFF, 0xDA,
    0x00, 0x08,
    0x01, 0x01, 0x00,
    0x00, 0x3F, 0x00,
    0x00, // pad entropy
    0xFF, 0xD9,
  ]);

  final out = BytesBuilder();
  out.add([0xFF, 0xD8]);
  out.add(xmpSeg);
  out.add(sof);
  out.add(sos);
  return out.takeBytes();
}

void main() {
  test('rated pick from xmp:Rating attribute', () {
    final bytes = _minimalJpegWithXmp(
      "<rdf:Description rdf:about='' "
      "xmlns:xmp='http://ns.adobe.com/xap/1.0/' "
      'xmp:Rating="4"/>',
    );
    final flags = JpegPickFlagsReader.readBytes(bytes);
    expect(flags.rating, 4);
    expect(flags.rated, isTrue);
    expect(flags.isPick, isTrue);
  });

  test('rated pick from xmp:Rating element', () {
    final bytes = _minimalJpegWithXmp(
      "<rdf:Description rdf:about='' "
      "xmlns:xmp='http://ns.adobe.com/xap/1.0/'>"
      '<xmp:Rating>3</xmp:Rating>'
      '</rdf:Description>',
    );
    final flags = JpegPickFlagsReader.readBytes(bytes);
    expect(flags.rating, 3);
    expect(flags.isPick, isTrue);
  });

  test('tagged pick from Photo Mechanic Tagged element', () {
    final bytes = _minimalJpegWithXmp(
      "<rdf:Description rdf:about='' "
      "xmlns:photomechanic='http://ns.adobe.com/photo-mechanic/1.0/'>"
      '<photomechanic:Tagged>True</photomechanic:Tagged>'
      '</rdf:Description>',
    );
    final flags = JpegPickFlagsReader.readBytes(bytes);
    expect(flags.tagged, isTrue);
    expect(flags.isPick, isTrue);
  });

  test('PMKeep counts as tagged', () {
    final bytes = _minimalJpegWithXmp(
      "<rdf:Description rdf:about='' "
      "xmlns:photomechanic='http://ns.adobe.com/photo-mechanic/1.0/'>"
      '<photomechanic:PMKeep>1</photomechanic:PMKeep>'
      '</rdf:Description>',
    );
    final flags = JpegPickFlagsReader.readBytes(bytes);
    expect(flags.tagged, isTrue);
  });

  test('unrated untagged is not a pick', () {
    final bytes = _minimalJpegWithXmp(
      "<rdf:Description rdf:about='' "
      "xmlns:xmp='http://ns.adobe.com/xap/1.0/' "
      "xmp:Rating='0'/>",
    );
    final flags = JpegPickFlagsReader.readBytes(bytes);
    expect(flags.isPick, isFalse);
  });

  test('XMP Protect counts as locked', () {
    final bytes = _minimalJpegWithXmp(
      "<rdf:Description rdf:about='' "
      "xmlns:xmp='http://ns.adobe.com/xap/1.0/'>"
      '<xmp:Protect>True</xmp:Protect>'
      '</rdf:Description>',
    );
    final flags = JpegPickFlagsReader.readBytes(bytes);
    expect(flags.locked, isTrue);
    expect(flags.isPick, isTrue);
  });
}
