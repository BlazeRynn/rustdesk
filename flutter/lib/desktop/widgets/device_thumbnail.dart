import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';

class DeviceThumbnail extends StatelessWidget {
  const DeviceThumbnail(
      {super.key,
      required this.platform,
      required this.online,
      required this.favorite,
      this.connect});

  final String platform;
  final bool online;
  final bool favorite;
  final VoidCallback? connect;

  List<Color> get palette {
    if (!online) return const [Color(0xff546679), Color(0xff8297ab)];
    return switch (platform) {
      kPeerPlatformMacOS => const [Color(0xff644199), Color(0xffc681ad)],
      kPeerPlatformAndroid => const [Color(0xff056c67), Color(0xff40b398)],
      kPeerPlatformLinux => const [Color(0xff94442c), Color(0xffdf934f)],
      _ => const [Color(0xff15448c), Color(0xff2699dd)],
    };
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
            begin: Alignment.bottomLeft,
            end: Alignment.topRight,
            colors: palette),
      ),
      child: CustomPaint(
        painter: const _Wallpaper(),
        child: Stack(fit: StackFit.expand, children: [
          Center(
              child: platform.isEmpty
                  ? const Icon(Icons.desktop_windows_outlined,
                      color: Colors.white, size: 22)
                  : ColorFiltered(
                      colorFilter:
                          const ColorFilter.mode(Colors.white, BlendMode.srcIn),
                      child: getPlatformImage(platform, size: 22))),
          if (favorite)
            Positioned(
                left: 5,
                top: 4,
                child: Tooltip(
                  message: translate('Favorites'),
                  child: const Icon(Icons.star_rounded,
                      color: Color(0xffffd166), size: 15),
                )),
          if (connect != null)
            Positioned(
                right: 3,
                top: 3,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: translate('Connect'),
                  constraints:
                      const BoxConstraints.tightFor(width: 23, height: 23),
                  onPressed: connect,
                  icon: const Icon(Icons.north_east_rounded,
                      color: Colors.white, size: 15),
                )),
        ]),
      ),
    );
  }
}

class _Wallpaper extends CustomPainter {
  const _Wallpaper();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    canvas.drawPath(
        Path()
          ..moveTo(0, h * .7)
          ..cubicTo(.42 * w, h * .95, .52 * w, h * .04, w, h * .24)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close(),
        Paint()..color = const Color(0x21ffffff));
    canvas.drawPath(
        Path()
          ..moveTo(0, h * .32)
          ..cubicTo(.28 * w, h * .38, .6 * w, h * 1.29, w, h * .54)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close(),
        Paint()..color = const Color(0x22042150));
  }

  @override
  bool shouldRepaint(_Wallpaper oldDelegate) => false;
}
