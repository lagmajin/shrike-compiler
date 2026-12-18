#ifdef __cplusplus
extern "C" {
#endif

int fm_add(int a, int b);
int fm_mul(int a, int b);
void fm_inc(int *p);
int fm_read(const int *p);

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

int fm_vec_sum(const struct FmVec *v);
int fm_point_sum(const FmPoint *p);
int fm_vec_x(FmVecPtr v);
FmInt fm_add2(FmInt a, FmInt b);

#ifdef __cplusplus
}
#endif
