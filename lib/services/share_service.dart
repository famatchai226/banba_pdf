import 'package:share_plus/share_plus.dart';

import '../models/doc_entry.dart';

Future<void> shareDocument(DocEntry entry) => SharePlus.instance.share(
  ShareParams(files: [XFile(entry.path)], subject: entry.name),
);
