import 'package:go_router/go_router.dart';
import '../../shared/features/authentication/presentation/employee_screen.dart';

GoRoute financeRoute() => GoRoute(
  path: '/finance',
  builder: (_, _) => const EmployeeScreen(title: 'Finance'),
);
