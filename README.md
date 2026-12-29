# Barakah Business Manager — Version 0.2.0

A first functional offline Android app foundation for Barakah Service Centre.

## Implemented in this version
- Bengali Android app shell and supplied Barakah logo on dashboard
- Local SQLite database
- Add/list products with purchase cost, extra unit cost, sale price, stock and low-stock threshold
- Record a sale for one product line, calculate total, record partial/full payment, payment method and due date
- Stock is reduced inside the same SQLite transaction as the sale
- Due list and partial due collection
- Record and list business expenses by category
- Dashboard summary for today's sales, today's received amount, today's expenses and total outstanding due
- PDF sales receipt generation, Android print sheet, and share sheet (WhatsApp can be selected if installed)

## Important limitations
This is an early MVP source project, not a finished production system and not an installable APK. Flutter/Dart SDK is not available in the build environment, so the project could not be compiled or device-tested here.

Not implemented yet:
- Cloud account, multi-device sync, automatic cloud backup and conflict handling
- Owner/staff login, roles and audit trail
- Scheduled local notifications for due reminders
- Purchase/supplier ledger, returns, multiple line items per invoice, barcode scanning
- Full cash/bank/mobile-wallet ledger and formal profit/loss reports
- Receipt branding image and Bengali PDF font embedding
- Automated tests, migration strategy, security review and release APK signing

## Build on a computer with Flutter installed
1. Extract the ZIP.
2. Open the project folder in Android Studio or a terminal.
3. Run `flutter create .` once to generate Android platform files if missing.
4. Run `flutter pub get`.
5. Run `flutter analyze` and `flutter test`.
6. Connect an Android phone with USB debugging enabled and run `flutter run`.
7. For a release APK, configure signing and run `flutter build apk --release`.

Database is stored locally on the device in `barakah_business_v1.db`. Uninstalling the app may remove local data. Export/backup is not yet implemented; do not use this build as the only record of real business transactions.

## Build an APK using GitHub Actions (no Android SDK on your own device)
1. Create a GitHub account and a **new empty repository** named `barakah-business-manager`.
2. Extract this ZIP. Upload the *contents* of the `barakah_business_manager_v1` folder to the repository root (so `pubspec.yaml`, `lib/`, `assets/` and `.github/` are at the top level).
3. In GitHub, open **Actions**. If prompted, enable workflows.
4. Select **Build Barakah Android APK** and tap **Run workflow**. Alternatively, pushing to `main` starts a build automatically.
5. Wait for the workflow to finish with a green check. Open that run, scroll to **Artifacts**, and download `Barakah-Business-Manager-APK`.
6. Extract the downloaded artifact ZIP. It contains `app-release.apk`. Transfer it to your Android phone and install it. Android may ask you to allow installation from that browser/file manager.

If the workflow fails, open the failed run and copy the first red error section. The APK is not produced until the build succeeds.

Note: GitHub Actions builds the APK; it does not make the unfinished features complete. This v0.2.0 source is an early local/offline MVP. Cloud sync, staff accounts, scheduled notifications and several advanced accounting features are not implemented yet. Test with sample data first and keep independent backups.
