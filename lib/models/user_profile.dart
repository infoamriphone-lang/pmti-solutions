import 'lesson.dart';

enum ApprovalStatus {
  pending('Pending'),
  approved('Approved'),
  rejected('Rejected');

  const ApprovalStatus(this.label);
  final String label;
}

class UserProfile {
  UserProfile.fromJson(Json data)
    : id = str(data, 'id'),
      email = str(data, 'email'),
      fullName = str(data, 'full_name'),
      status = ApprovalStatus.values.byName(str(data, 'status')),
      reservedAdmin = data['role'] == 'admin',
      canAccess = data['can_access'] == true,
      createdAt = DateTime.parse(str(data, 'created_at')).toLocal();

  final String id;
  final String email;
  final String fullName;
  final ApprovalStatus status;
  final bool reservedAdmin;
  final bool canAccess;
  final DateTime createdAt;

  bool get isAdmin => reservedAdmin && canAccess;
}
