const zyntraPasswordPolicyMessage =
    'Password must be at least 8 characters long and include uppercase, lowercase, a number, and a special character.';

bool zyntraIsStrongPassword(String password) {
  if (password.length < 8) {
    return false;
  }
  if (!RegExp(r'[A-Z]').hasMatch(password)) {
    return false;
  }
  if (!RegExp(r'[a-z]').hasMatch(password)) {
    return false;
  }
  if (!RegExp(r'\d').hasMatch(password)) {
    return false;
  }
  if (!RegExp(r'[^A-Za-z0-9]').hasMatch(password)) {
    return false;
  }
  return true;
}
