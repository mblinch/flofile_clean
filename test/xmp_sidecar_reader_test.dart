import 'dart:convert';
import 'dart:typed_data';

import 'package:quick_cap/metadata/xmp_sidecar_reader.dart';
import 'package:quick_cap/services/iptc_template_import_service.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _b(String s) => Uint8List.fromList(utf8.encode(s));

const _attributeStyle = '''﻿<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/"
    xmlns:Iptc4xmpCore="http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/"
    xmlns:dc="http://purl.org/dc/elements/1.1/"
    photoshop:City="Toronto"
    photoshop:State="ON"
    photoshop:Country="Canada"
    photoshop:Credit="Imagn Images"
    photoshop:Source="Imagn Images"
    photoshop:AuthorsPosition="Staff"
    photoshop:Category="S"
    Iptc4xmpCore:Location="Scotiabank Arena"
    Iptc4xmpCore:CountryCode="CAN">
   <dc:creator><rdf:Seq><rdf:li>Nick Turchiaro</rdf:li></rdf:Seq></dc:creator>
   <dc:rights><rdf:Alt><rdf:li xml:lang="x-default">Imagn Images</rdf:li></rdf:Alt></dc:rights>
   <dc:subject><rdf:Bag><rdf:li>hockey</rdf:li><rdf:li>NHL</rdf:li></rdf:Bag></dc:subject>
   <photoshop:SupplementalCategories><rdf:Bag><rdf:li>HKN</rdf:li></rdf:Bag></photoshop:SupplementalCategories>
   <Iptc4xmpCore:CreatorContactInfo rdf:parseType="Resource">
    <Iptc4xmpCore:CiAdrCity>Ignored</Iptc4xmpCore:CiAdrCity>
   </Iptc4xmpCore:CreatorContactInfo>
  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>
<?xpacket end="w"?>''';

const _elementStyle = '''<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/">
   <photoshop:City>Buffalo</photoshop:City>
   <photoshop:Credit>Imagn Images</photoshop:Credit>
  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>''';

void main() {
  test('reads attribute-style XMP template into panel values', () {
    final meta = XmpSidecarReader.readBytes(_b(_attributeStyle))!;
    final panel = IptcTemplateImportService.panelValuesFromExiftool(meta);
    expect(panel['City'], 'Toronto');
    expect(panel['Province/State'], 'ON');
    expect(panel['Country'], 'Canada');
    expect(panel['Country Code'], 'CAN');
    expect(panel['Credit'], 'Imagn Images');
    expect(panel['Source'], 'Imagn Images');
    expect(panel['Copyright'], 'Imagn Images');
    expect(panel['Creator'], 'Nick Turchiaro');
    expect(panel['Job Title'], 'Staff');
    expect(panel['Category'], 'S');
    expect(panel['Stadium'], 'Scotiabank Arena');
    expect(panel['Keywords'], 'hockey, NHL');
    expect(panel['Supp Cat 1'], 'HKN');
    expect(panel['City'], isNot('Ignored'));
  });

  test('reads element-style XMP', () {
    final meta = XmpSidecarReader.readBytes(_b(_elementStyle))!;
    final panel = IptcTemplateImportService.panelValuesFromExiftool(meta);
    expect(panel['City'], 'Buffalo');
    expect(panel['Credit'], 'Imagn Images');
  });

  test('UTF-16 XMP with BOM', () {
    final units = _elementStyle.codeUnits;
    final bytes = <int>[0xFF, 0xFE];
    for (final u in units) {
      bytes..add(u & 0xFF)..add(u >> 8);
    }
    final meta = XmpSidecarReader.readBytes(Uint8List.fromList(bytes))!;
    expect(meta['City'], 'Buffalo');
  });

  test('non-XML returns null', () {
    expect(XmpSidecarReader.readBytes(_b('not xml')), isNull);
  });
}
