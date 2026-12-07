#include "process_protection.h"

bool ProtectProcessFromSameUser(ProcessProtectionFailure* failure) {
  (void)failure;
  return true;
}

std::wstring DescribeProcessProtectionFailure(const ProcessProtectionFailure& failure) {
  (void)failure;
  return L"";
}
