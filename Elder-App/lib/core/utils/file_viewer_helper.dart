import 'file_viewer_stub.dart'
    if (dart.library.html) 'file_viewer_web.dart' as viewer;

void openDocumentFile(String url, {String? filename}) {
  viewer.openDocumentUrl(url, filename: filename);
}
