typedef struct VkHandle_T *VkHandle;

VkHandle vk_make_handle(int id);
int vk_handle_id(VkHandle h);
int vk_create_handle(int id, VkHandle *out);
