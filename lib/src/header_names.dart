/// The first name in [names] that equals an earlier one ignoring case, such
/// as `Content-Type` after `content-type`, or null when every name is
/// distinct.
///
/// HTTP header names are case-insensitive, and a client sends only one of
/// two such names (dart:io keeps the last), while a checker reading the map
/// may find the first: the header checked would not be the header sent.
String? headerNameRepeatedIgnoringCase(Iterable<String> names) {
  final seen = <String>{};
  for (final name in names) {
    if (!seen.add(name.toLowerCase())) return name;
  }
  return null;
}
