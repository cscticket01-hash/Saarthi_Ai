/// Managed school reads can include a cold Apps Script execution. Keep the
/// client beyond the broker's 90-second execution window, but bounded. Queue
/// submission/status calls retain their short deadline and durable retry rules.
const schoolReadTimeout = Duration(seconds: 105);

/// Refresh ID requires two sequential reads: dashboard manifest, then PDF.
const schoolIdLoadTimeout = Duration(seconds: 225);

// The broker verifies the session and reads the selected template in separate
// provider calls. Allow both bounded calls to finish, plus transport overhead.
const schoolIdTemplateRequestTimeout = Duration(seconds: 210);

Duration managedSchoolRequestTimeout(String action) {
  if (action == 'mobile_current_id_template') {
    return schoolIdTemplateRequestTimeout;
  }
  return const {
        'mobile_complaint',
        'mobile_complaints',
        'mobile_login_otp_options',
        'mobile_login_otp_email',
        'mobile_login_otp_school',
        'mobile_login',
        'mobile_refresh',
        'mobile_dashboard',
        'mobile_document',
        'mobile_attendance_list',
        'mobile_class_roster',
        'mobile_class_submit',
        'mobile_asset',
        'mobile_notice',
      }.contains(action)
      ? schoolReadTimeout
      : const Duration(seconds: 25);
}
