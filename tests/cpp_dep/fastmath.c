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

int fm_vec_sum(const struct FmVec *v) { return v->x + v->y; }
int fm_point_sum(const FmPoint *p) { return p->a + p->b; }
int fm_vec_x(FmVecPtr v) { return v->x; }
FmInt fm_add2(FmInt a, FmInt b) { return a + b; }
