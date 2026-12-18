int fm_add(int a, int b) { return a + b; }
int fm_mul(int a, int b) { return a * b; }
void fm_inc(int *p) { *p += 1; }
int fm_read(const int *p) { return *p; }

struct FmVec {
  int x;
  int y;
};

typedef struct FmPoint {
  int a;
  int b;
} FmPoint;

typedef int FmInt;
typedef struct FmVec *FmVecPtr;
typedef void *FmHandle;

enum FmMode {
  FM_OFF = 0,
  FM_FAST = 5,
  FM_SLOW
};

typedef enum FmStatus {
  FM_OK = 0,
  FM_ERR = -1
} FmStatus;

struct FmArr {
  int v[4];
};

int fm_arr_sum(const struct FmArr *a) {
  int s = 0;
  for (int i = 0; i < 4; i++) s += a->v[i];
  return s;
}

double fm_scale(double x, double y) { return x * y; }
void fm_set_ptr(int **out, int *value) { *out = value; }
int fm_strlen(const char *s) {
  int n = 0;
  while (s[n] != '\0') n++;
  return n;
}

int fm_vec_sum(const struct FmVec *v) { return v->x + v->y; }
int fm_point_sum(const FmPoint *p) { return p->a + p->b; }
int fm_vec_x(FmVecPtr v) { return v->x; }
FmInt fm_add2(FmInt a, FmInt b) { return a + b; }
enum FmMode fm_mode_get(void) { return FM_FAST; }
FmStatus fm_status(enum FmMode m) { return m == FM_FAST ? FM_OK : FM_ERR; }
