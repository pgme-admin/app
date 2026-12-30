/// Other links for the same UPI payment, in the order to try them, when the
/// app a checkout page asked for cannot be opened.
///
/// Zoho's payment form opens a chosen UPI app with that app's own link
/// (`gpay://upi/pay?pa=...`, `phonepe://pay?pa=...`, `paytmmp://...`). If the
/// app is not on the phone, or does not answer that link, nothing opened and
/// Zoho said "Couldn't redirect to GPay" (30 Dec 2026). The payment itself is
/// the part after `?` (payee `pa`, amount, reference), which any UPI app can
/// pay, so:
///  * Google Pay is tried again by its older Android link, `tez://upi/pay`;
///  * then `upi://pay`, which offers the payment to every UPI app installed.
///
/// Returns nothing for a link that is not a UPI payment (no payee) or is
/// already the plain `upi://` link.
List<String> upiLaunchFallbacks(String url) {
  final colon = url.indexOf(':');
  final question = url.indexOf('?');
  if (colon <= 0 || question < 0 || question < colon) return const [];
  final scheme = url.substring(0, colon).toLowerCase();
  if (scheme == 'upi' || scheme == 'http' || scheme == 'https' || scheme == 'intent') {
    return const [];
  }
  final query = url.substring(question + 1);
  if (!RegExp(r'(^|&)pa=[^&]+').hasMatch(query)) return const [];
  return [
    if (scheme == 'gpay') 'tez://upi/pay?$query',
    'upi://pay?$query',
  ];
}
