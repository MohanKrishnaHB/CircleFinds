import 'package:flutter/material.dart';

import '../../core/models/product_item.dart';
import '../../shared/utils/fade_through.dart';
import '../../shared/utils/toast.dart';
import '../products/add_review/seek_requests_page.dart';
import '../products/product_detail_page.dart';
import '../profile/follow_list_page.dart';
import '../profile/follow_requests_page.dart';
import '../profile/user_profile_page.dart';
import 'notifications_page.dart';

/// Enough of a product for ProductDetailPage to load the rest itself.
ProductItem productStub({required int id, String title = '', String photo = ''}) => ProductItem(
      id: '$id',
      productId: '$id',
      title: title,
      link: '',
      photo: photo,
      rating: 0,
      review: '',
      ownerId: 0,
      ownerUserName: '',
      profileLink: '',
    );

/// Opens the screen a tapped push is about — the `screen` key the backend
/// sets in core/push.py's `_compose`.
void openPushTarget(Map<String, dynamic> data) {
  final navigator = rootNavigatorKey.currentState;
  if (navigator == null) return;

  final productId = int.tryParse('${data['product_id'] ?? ''}');
  final userId = int.tryParse('${data['user_id'] ?? ''}');
  switch (data['screen']) {
    case 'product' when productId != null:
      navigator.push(FadeThroughRoute(
        builder: (_) => ProductDetailPage(
          product: productStub(
            id: productId,
            title: '${data['product_title'] ?? ''}',
            photo: '${data['product_photo'] ?? ''}',
          ),
        ),
      ));
    case 'follow_requests':
      navigator.push(MaterialPageRoute(builder: (_) => const FollowRequestsPage()));
    case 'profile' when userId != null:
      navigator.push(MaterialPageRoute(builder: (_) => UserProfilePage(userId: userId)));
    case 'followers' when userId != null:
      navigator.push(MaterialPageRoute(
        builder: (_) => FollowListPage(userId: userId, title: 'Followers', mode: FollowListMode.followers),
      ));
    case 'asks':
      navigator.push(MaterialPageRoute(builder: (_) => const SeekRequestsPage()));
    default:
      navigator.push(MaterialPageRoute(builder: (_) => const NotificationsPage()));
  }
}
