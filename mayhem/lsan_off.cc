// Leak detection off at build time (ASan and UBSan stay on).
extern "C" int __lsan_is_turned_off() { return 1; }
