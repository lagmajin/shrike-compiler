#ifndef NM_BRIDGE_H
#define NM_BRIDGE_H

#ifdef __cplusplus
extern "C" {
#endif

float nm_dot3(float ax, float ay, float az, float bx, float by, float bz);
void nm_cross3(float ax, float ay, float az, float bx, float by, float bz,
               float *cx, float *cy, float *cz);
float nm_length3(float x, float y, float z);
float nm_dot4(float ax, float ay, float az, float aw,
              float bx, float by, float bz, float bw);
float nm_det4_identity(void);
float nm_det4(const float *m);

#ifdef __cplusplus
}
#endif

#endif

