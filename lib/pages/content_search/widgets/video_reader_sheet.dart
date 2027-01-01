import 'package:PiliPlus/pages/content_search/controller.dart';
import 'package:PiliPlus/pages/content_search/widgets/video_companion_sheet.dart';
import 'package:material_ui/material_ui.dart';

class VideoContentReaderSheet extends StatelessWidget {
  const VideoContentReaderSheet({
    super.key,
    required this.controller,
    required this.bvid,
    this.title,
    this.part = 1,
  });

  final ContentSearchController controller;
  final String bvid;
  final String? title;
  final int part;

  @override
  Widget build(BuildContext context) {
    return VideoCompanionSheet(
      controller: controller,
      bvid: bvid,
      title: title,
      part: part,
    );
  }
}
