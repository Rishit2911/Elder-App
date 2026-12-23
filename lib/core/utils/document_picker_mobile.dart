import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';

class PickedDocument {
  final String name;
  final Uint8List bytes;
  PickedDocument({required this.name, required this.bytes});
}

Future<PickedDocument?> pickMedicalDocument() async {
  try {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
    );
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return null;
    return PickedDocument(name: file.name, bytes: bytes);
  } catch (e) {
    return null;
  }
}
