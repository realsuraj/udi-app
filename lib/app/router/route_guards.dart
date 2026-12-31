String? roleRedirect(String role, String location) {
  if (role == 'FINANCE') return location == '/finance' ? null : '/finance';
  if (const {
    'PROMOTER_MANAGER',
    'INVENTORY_MANAGER',
    'ASM',
    'HO',
    'BRAND_MANAGER',
    'ADMIN',
    'SUPER_ADMIN',
  }.contains(role)) {
    return location == '/trackers' ? null : '/trackers';
  }
  if (role != 'PROMOTER') {
    return location == '/employee' ? null : '/employee';
  }
  if (location == '/finance' ||
      location == '/trackers' ||
      location == '/employee' ||
      location == '/change-password' ||
      location == '/' ||
      location == '/login') {
    return '/sales';
  }
  return null;
}
