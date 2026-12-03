/// Reading the few nested XML shapes UPnP sends that `flattenXml` cannot
/// (it keeps only the first element of a name): the services of a device
/// description, the items of a DIDL-Lite listing and the groups of a Sonos
/// zone topology. Not a general XML parser: names are matched without
/// their namespace prefix, and an element is not expected to hold another
/// of its own name.
library;

export '../../devices/xml_reply.dart' show escapeXml, flattenXml, soapRequest;

/// One element: its attributes, without namespace prefixes, and the raw
/// XML inside it.
class XmlElement {
  const XmlElement(this.name, this.attributes, this.inner);

  final String name;
  final Map<String, String> attributes;
  final String inner;

  /// The text of the first child element [name], unescaped, or null.
  String? child(String name) {
    final found = xmlElements(inner, name).firstOrNull;
    return found == null ? null : xmlText(found.inner);
  }

  /// Every child element [name].
  List<XmlElement> children(String name) => xmlElements(inner, name);

  String? operator [](String attribute) => attributes[attribute];
}

/// Every element called [name] in [xml], in order, matched without its
/// namespace prefix (`dc:title` is `title`).
List<XmlElement> xmlElements(String xml, String name) {
  final out = <XmlElement>[];
  final open = RegExp(
    '<(?:[A-Za-z_][\\w.-]*:)?${RegExp.escape(name)}(\\s[^>]*?)?(/?)>',
  );
  var at = 0;
  while (true) {
    final m = open.allMatches(xml, at).firstOrNull;
    if (m == null) break;
    final attributes = _attributes(m[1] ?? '');
    if (m[2] == '/') {
      out.add(XmlElement(name, attributes, ''));
      at = m.end;
      continue;
    }
    final close = RegExp('</(?:[A-Za-z_][\\w.-]*:)?${RegExp.escape(name)}\\s*>')
        .allMatches(xml, m.end)
        .firstOrNull;
    if (close == null) break;
    out.add(XmlElement(name, attributes, xml.substring(m.end, close.start)));
    at = close.end;
  }
  return out;
}

/// The text of an element's inside: CDATA kept, tags dropped, entities
/// read.
String xmlText(String inner) {
  final cdata = RegExp(r'^\s*<!\[CDATA\[([\s\S]*?)\]\]>\s*$').firstMatch(inner);
  if (cdata != null) return cdata[1]!;
  if (inner.contains('<')) {
    return xmlUnescape(inner.replaceAll(RegExp(r'<[^>]*>'), '')).trim();
  }
  return xmlUnescape(inner).trim();
}

/// [text] with the five named entities and numeric ones read.
String xmlUnescape(String text) => text.replaceAllMapped(
  RegExp(r'&(#x[0-9A-Fa-f]{1,6}|#\d{1,7}|lt|gt|amp|quot|apos);'),
  (m) {
    final e = m[1]!;
    if (e.startsWith('#')) {
      final code = e.startsWith('#x')
          ? int.parse(e.substring(2), radix: 16)
          : int.parse(e.substring(1));
      return code > 0x10ffff ? m[0]! : String.fromCharCode(code);
    }
    return const {
      'lt': '<',
      'gt': '>',
      'amp': '&',
      'quot': '"',
      'apos': "'",
    }[e]!;
  },
);

final _attribute = RegExp(r'''([^\s=/>]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');

Map<String, String> _attributes(String text) => {
  for (final a in _attribute.allMatches(text))
    if (!a[1]!.startsWith('xmlns')) _local(a[1]!): xmlText(a[2] ?? a[3] ?? ''),
};

String _local(String name) {
  final colon = name.lastIndexOf(':');
  return colon < 0 ? name : name.substring(colon + 1);
}
