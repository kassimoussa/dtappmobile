import 'package:material_ui/material_ui.dart';
import 'package:dtservices/widgets/glass_app_bar.dart';
import 'package:dtservices/widgets/settings_card.dart';
import 'package:provider/provider.dart';
import '../../../constants/app_theme.dart';
import '../../../utils/responsive_size.dart';
import '../../../providers/auth_provider.dart';
import '../../../routes/custom_route_transitions.dart';
import 'change_pin_screen.dart';
import 'pin_reset_screen.dart';
import '../../../../generated/l10n/app_localizations.dart';

class PinManagementScreen extends StatelessWidget {
  const PinManagementScreen({super.key});

  @override
  Widget build(BuildContext context) {
    ResponsiveSize.init(context);

    return Scaffold(
      backgroundColor: AppTheme.backgroundGrey,
      body: Stack(
        children: [
          Positioned(
            top: -100,
            left: -100,
            right: -100,
            child: Container(
              height: 350,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    AppTheme.dtBlueO08,
                    Colors.transparent,
                  ],
                  radius: 0.8,
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                GlassAppBar(title: AppLocalizations.of(context)!.pinManagementTitle),
                Expanded(
                  child: Stack(
                    children: [
                      Padding(
                        padding: EdgeInsets.all(ResponsiveSize.getWidth(AppTheme.spacingL)),
                        child: SettingsCard(
                          children: [
                            SettingsTile(
                              label: AppLocalizations.of(context)!.changePinTitle,
                              onTap: () {
                                Navigator.of(context).push(
                                  CustomRouteTransitions.slideRightRoute(
                                    page: const ChangePinScreen(),
                                  ),
                                );
                              },
                            ),
                            SettingsTile(
                              label: AppLocalizations.of(context)!.forgotPinOption,
                              onTap: () => _handleForgotPin(context),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }


  /// Le parcours « PIN oublié » : SMS de réinitialisation puis nouveau PIN.
  void _handleForgotPin(BuildContext context) {
    final phoneNumber = context.read<AuthProvider>().phoneNumber;
    if (phoneNumber == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.phoneNotFound)),
      );
      return;
    }
    Navigator.of(context).push(
      CustomRouteTransitions.slideRightRoute(
        page: PinResetScreen(phoneNumber: phoneNumber),
      ),
    );
  }
}
