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

int fm_arr_sum(const struct FmArr *a);
double fm_scale(double x, double y);
void fm_set_ptr(int **out, int *value);
int fm_strlen(const char *s);

int fm_vec_sum(const struct FmVec *v);
int fm_point_sum(const FmPoint *p);
int fm_vec_x(FmVecPtr v);
FmInt fm_add2(FmInt a, FmInt b);
enum FmMode fm_mode_get(void);
FmStatus fm_status(enum FmMode m);

#ifdef __cplusplus
}
#endif
