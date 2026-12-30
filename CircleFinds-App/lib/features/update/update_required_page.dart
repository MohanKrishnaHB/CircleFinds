import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/app_theme.dart';
import '../../core/state/session_controller.dart';
import '../../shared/widgets/brand_logo.dart';

/// Blocking, non-dismissible screen shown when the installed build is below
/// the backend's configured minimum (see SessionController._checkVersionGate).
/// Shown ahead of every other root-gate branch in CircleFindsApp, whether or
/// not the user is logged in. Pull-to-refresh re-checks the backend — lets
/// someone who's already updated (or an admin who just relaxed the
/// threshold) get past this without force-quitting the app.
class UpdateRequiredPage extends StatelessWidget {
  const UpdateRequiredPage({super.key, required this.storeUrl});

  final String storeUrl;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppTheme.primaryBackground,
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: () => context.read<SessionController>().recheckVersionGate(),
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: constraints.maxHeight),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const BrandMark(height: 96),
                            const SizedBox(height: 24),
                            Text(
                              'Update Required',
                              textAlign: TextAlign.center,
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineMedium
                                  ?.copyWith(fontSize: 26),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              "There's a newer version of CircleFinds. Please update to keep using the app.",
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                                    color: AppTheme.secondaryText,
                                  ),
                            ),
                            const SizedBox(height: 28),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                onPressed: () => launchUrl(
                                  Uri.parse(storeUrl),
                                  mode: LaunchMode.externalApplication,
                                ),
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Text('Update Now'),
                                ),
                              ),
                            ),
                            const SizedBox(height: 20),
                            Text(
                              'Already updated? Pull down to check again.',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: AppTheme.secondaryText,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
