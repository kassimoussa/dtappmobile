import 'package:dtservices/models/app_notification.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('catégorie affichée selon le type du push', () {
    test('les opérations d’argent sont des transactions, payeur comme '
        'bénéficiaire', () {
      for (final type in [
        'credit_transfer',
        'voucher_refill',
        'voucher_gift_received',
        'offer_purchase',
        'offer_gift',
        'low_balance',
      ]) {
        expect(
          AppNotification.channelFromType(type),
          NotificationChannel.transactions,
          reason: type,
        );
      }
    });

    test('sécurité et rappel de forfait ont leur catégorie', () {
      expect(
        AppNotification.channelFromType('otp'),
        NotificationChannel.security,
      );
      expect(
        AppNotification.channelFromType(AppNotification.forfaitExpiryType),
        NotificationChannel.forfait,
      );
    });

    test('un type inconnu ou absent est une promotion', () {
      expect(
        AppNotification.channelFromType('nouveau_type'),
        NotificationChannel.promotions,
      );
      expect(
        AppNotification.channelFromType(null),
        NotificationChannel.promotions,
      );
    });
  });
}
