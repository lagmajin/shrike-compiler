struct VkHandle_T {
  int id;
};
typedef struct VkHandle_T *VkHandle;

static struct VkHandle_T vk_pool[4];
static int vk_used = 0;

VkHandle vk_make_handle(int id) {
  struct VkHandle_T *h = &vk_pool[vk_used & 3];
  vk_used++;
  h->id = id;
  return h;
}

int vk_handle_id(VkHandle h) { return h ? h->id : -1; }

int vk_create_handle(int id, VkHandle *out) {
  if (!out) return -1;
  *out = vk_make_handle(id);
  return 0;
}
