int pick(int t) {
    switch (t) {
    case 0: return 11;  case 1: return 42;  case 2: return 7;
    case 3: return 99;  case 4: return 3;   case 5: return 64;
    default: return -1;
    }
}
extern void a(void), b(void), c(void), d(void), e(void);
void go(int t) {
    switch (t) { case 0: a(); break; case 1: b(); break; case 2: c(); break;
                 case 3: d(); break; case 4: e(); break; }
}
