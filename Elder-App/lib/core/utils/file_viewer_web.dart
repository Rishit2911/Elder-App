// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;

void openDocumentUrl(String url, {String? filename}) {
  final anchor = html.AnchorElement(href: url)
    ..target = '_blank';
  if (filename != null) {
    anchor.download = filename;
  }
  anchor.click();
}
