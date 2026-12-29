/// School-scoped, selected-month fee ledger visibility policy.
///
/// This is strictly a *display* filter. It shows unpaid and partially paid
/// students in Available Students; only fully PAID students are hidden.
bool showInUnpaidStudentList(Map<String, dynamic>? ledger) {
  if (ledger == null) return true;
  if (ledger['paidByDonation'] == true) return false;
  final status = (ledger['status'] ?? '').toString().toUpperCase();
  if (status == 'PAID') return false;
  if (status == 'PARTIAL' || status == 'PARTIAL PAID') return true;
  final amount = ledger['totalPaid'];
  final paid = amount is num
      ? amount.toDouble()
      : double.tryParse(amount?.toString() ?? '') ?? 0.0;
  final expectedRaw = ledger['expectedAmount'];
  final expected = expectedRaw is num
      ? expectedRaw.toDouble()
      : double.tryParse(expectedRaw?.toString() ?? '') ?? 0.0;
  if (expected > 0 && paid >= expected) return false;
  if (paid > 0) return true;
  final paymentId = ledger['lastPaymentId']?.toString().trim() ?? '';
  return paymentId.isEmpty;
}
