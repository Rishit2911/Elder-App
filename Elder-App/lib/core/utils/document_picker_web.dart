// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:typed_data';
import 'dart:async';

class PickedDocument {
  final String name;
  final Uint8List bytes;
  PickedDocument({required this.name, required this.bytes});
}

Future<PickedDocument?> pickMedicalDocument() async {
  final completer = Completer<PickedDocument?>();
  final uploadInput = html.FileUploadInputElement()
    ..accept = '.pdf,application/pdf,image/png,image/jpeg,image/jpg,image/webp'
    ..style.display = 'none';

  html.document.body?.children.add(uploadInput);

  uploadInput.onChange.listen((e) {
    final files = uploadInput.files;
    if (files != null && files.isNotEmpty) {
      final file = files[0];
      final reader = html.FileReader();
      reader.onLoadEnd.listen((e) {
        uploadInput.remove();
        try {
          final res = reader.result;
          if (res is Uint8List) {
            completer.complete(PickedDocument(name: file.name, bytes: res));
          } else if (res is ByteBuffer) {
            completer.complete(PickedDocument(name: file.name, bytes: res.asUint8List()));
          } else if (res is List<int>) {
            completer.complete(PickedDocument(name: file.name, bytes: Uint8List.fromList(res)));
          } else {
            completer.complete(null);
          }
        } catch (_) {
          completer.complete(null);
        }
      });
      reader.onError.listen((e) {
        uploadInput.remove();
        completer.complete(null);
      });
      reader.readAsArrayBuffer(file);
    } else {
      uploadInput.remove();
      completer.complete(null);
    }
  });

  uploadInput.click();
  return completer.future;
}
