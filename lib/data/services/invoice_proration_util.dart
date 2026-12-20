import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';

/// Invoice amount proration result for a single order
class ProratedOrderAmount {
  final Order order;
  final double proratedInvoiceAmount;
  final bool isProrated;

  ProratedOrderAmount({
    required this.order,
    required this.proratedInvoiceAmount,
    required this.isProrated,
  });
}

/// Invoice amount proration result for all orders linked to an invoice
class ProrationResult {
  final List<ProratedOrderAmount> orderAmounts;
  final bool needsProration;

  ProrationResult({required this.orderAmounts, required this.needsProration});
}

final class InvalidProrationException implements Exception {
  const InvalidProrationException();
  @override
  String toString() => '无法分摊发票，请核对票面金额和关联订单实付';
}

/// Proportional allocation used by both PDF and spreadsheet exports.
class InvoiceProrationUtil {
  /// An invoice shared by several orders is always labelled as prorated.
  /// If the invoice doesn't exceed the payments, neither does any share.
  static ProrationResult calculate({
    required Invoice invoice,
    required List<Order> orders,
  }) {
    if (orders.isEmpty) {
      return ProrationResult(orderAmounts: [], needsProration: false);
    }

    // Single order: no proration needed, use full invoice amount
    if (orders.length == 1) {
      return ProrationResult(
        orderAmounts: [
          ProratedOrderAmount(
            order: orders.first,
            proratedInvoiceAmount: invoice.totalAmount,
            isProrated: false,
          ),
        ],
        needsProration: false,
      );
    }

    // Round the source amounts once. Multiplying two cent amounts can
    // overflow a 64-bit integer even for supported eight-digit payments.
    BigInt cents(double value) {
      if (!value.isFinite || value < 0) throw const InvalidProrationException();
      return BigInt.from((value * 100).round());
    }

    final target = cents(invoice.totalAmount);
    final paid = [for (final order in orders) cents(order.amount)];
    final total = paid.fold(BigInt.zero, (sum, amount) => sum + amount);
    if (total == BigInt.zero && target != BigInt.zero) {
      throw const InvalidProrationException();
    }

    final shares = paid.toList();
    if (target != total) {
      // Largest remainder method. Keep output order independent of the
      // ranking so that partial proofs and full exports agree to the cent.
      final remainders = <BigInt>[];
      var left = target;
      for (var i = 0; i < orders.length; i++) {
        final numerator = paid[i] * target;
        shares[i] = numerator ~/ total;
        remainders.add(numerator.remainder(total));
        left -= shares[i];
      }
      if (left > BigInt.zero) {
        final ranked = List.generate(orders.length, (i) => i)
          ..sort((a, b) {
            final byFraction = remainders[b].compareTo(remainders[a]);
            if (byFraction != 0) return byFraction;
            final byId = (orders[a].id ?? 0).compareTo(orders[b].id ?? 0);
            return byId != 0 ? byId : a.compareTo(b);
          });
        for (final i in ranked.take(left.toInt())) {
          shares[i] += BigInt.one;
        }
      }
    }
    return ProrationResult(
      orderAmounts: [
        for (var i = 0; i < orders.length; i++)
          ProratedOrderAmount(
            order: orders[i],
            proratedInvoiceAmount: shares[i].toDouble() / 100,
            isProrated: true,
          ),
      ],
      needsProration: true,
    );
  }
}
