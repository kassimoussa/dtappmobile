import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../models/banner.dart';
import '../services/banner_service.dart';
import '../constants/app_theme.dart';
import '../utils/external_link.dart';
import '../utils/responsive_size.dart';
import '../utils/safe_link.dart';

class BannerSlider extends StatefulWidget {
  const BannerSlider({super.key});

  @override
  State<BannerSlider> createState() => _BannerSliderState();
}

class _BannerSliderState extends State<BannerSlider> {
  /// Page de départ, assez loin pour pouvoir aussi défiler vers l'arrière.
  static const int _initialPage = 5000;

  List<PromoBanner> _banners = [];
  bool _isLoading = true;
  late final PageController _pageController;
  Timer? _autoScrollTimer;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _initialPage);
    _loadBanners();
  }

  @override
  void dispose() {
    _autoScrollTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _loadBanners() async {
    try {
      final banners = await BannerService.getBanners();
      if (mounted) {
        setState(() {
          _banners = banners;
          _isLoading = false;
        });
        if (_banners.length > 1) {
          _startAutoScroll();
        }
      }
    } catch (e) {
      debugPrint('Erreur chargement bannières: $e');
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _startAutoScroll() {
    _autoScrollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || !_pageController.hasClients) return;
      _pageController.nextPage(
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOut,
      );
    });
  }

  Future<void> _onBannerTap(PromoBanner banner) async {
    // Le lien vient du serveur : HTTPS seulement (voir parseWebLink).
    final uri = parseWebLink(banner.link);
    if (uri == null) return;
    await openExternalLink(uri);
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return SizedBox(
        height: ResponsiveSize.getHeight(120),
        child: const Center(
          child: CircularProgressIndicator(
            valueColor: AlwaysStoppedAnimation<Color>(AppTheme.dtBlue),
          ),
        ),
      );
    }

    if (_banners.isEmpty) return const SizedBox.shrink();

    final double sliderHeight = ResponsiveSize.getHeight(100);

    return Column(
      children: [
        SizedBox(
          height: sliderHeight,
          // Pas de `itemCount` : avec un nombre de pages fini, Flutter
          // extrapole la longueur totale depuis le milieu, et les arrondis
          // déclenchent son assertion « not an even multiple of itemExtent ».
          child: PageView.builder(
            controller: _pageController,
            itemBuilder: (context, index) {
              final banner = _banners[index % _banners.length];
              return GestureDetector(
                onTap: () => _onBannerTap(banner),
                child: Container(
                  margin: EdgeInsets.symmetric(
                    horizontal: ResponsiveSize.getWidth(4),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(
                      ResponsiveSize.getWidth(AppTheme.radiusM),
                    ),
                    child: CachedNetworkImage(
                      imageUrl: banner.imageUrl,
                      fit: BoxFit.fill,
                      width: double.infinity,
                      height: sliderHeight,
                      placeholder: (context, url) => Container(
                        color: Colors.grey[200],
                        child: const Center(
                          child: CircularProgressIndicator(
                            valueColor: AlwaysStoppedAnimation<Color>(
                              AppTheme.dtBlue,
                            ),
                          ),
                        ),
                      ),
                      errorWidget: (context, url, error) => Container(
                        color: Colors.grey[200],
                        child: Center(
                          child: Icon(
                            Icons.image_not_supported_outlined,
                            color: Colors.grey[400],
                            size: ResponsiveSize.getFontSize(40),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
