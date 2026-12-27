#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_ASSERT_H
#define DSTMLITE_SYNTAX_ASSERT_H
void __precheck_assert_fail(const char *, const char *, int);
#define assert(condition) ((condition) ? (void)0 : __precheck_assert_fail(#condition, __FILE__, __LINE__))
#endif
