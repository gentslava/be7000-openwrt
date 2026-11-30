#include <linux/device.h>
#include <linux/init.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/regmap.h>

static bool apply;
module_param(apply, bool, 0400);
MODULE_PARM_DESC(apply, "Apply QSDK PCS EEE controls until this diagnostic module is removed");

static struct device *pcs;
static struct regmap *map;
static unsigned int completed;

static struct pcs_eee_control {
    unsigned int reg;
    unsigned int mask;
    unsigned int value;
    unsigned int saved;
} controls[] = {
    { 0x38006, 0x0f40, 0x0140, 0 },
    { 0x38008, 0x1fff, 0x16ca, 0 },
    { 0x38009, 0x3fff, 0x1cc8, 0 },
    { 0x3800b, 0x0101, 0x0101, 0 },
    { 0x38006, 0x0003, 0x0003, 0 },
};

static void restore_controls(void)
{
    while (completed) {
        const struct pcs_eee_control *ctl = &controls[--completed];
        int ret = regmap_update_bits(map, ctl->reg, ctl->mask, ctl->saved);

        if (ret)
            dev_err(pcs, "EEE test restoration failed for %#x: %d\n", ctl->reg, ret);
    }
}

static int __init pcs_eee_lab_init(void)
{
    unsigned int i;
    int ret = -ENODEV;

    if (!of_machine_is_compatible("xiaomi,be7000"))
        return ret;

    pcs = bus_find_device_by_name(&platform_bus_type, NULL, "7a00000.ethernet-pcs");
    if (!pcs)
        return ret;
    device_lock(pcs);
    if (!pcs->driver || !of_device_is_compatible(pcs->of_node, "qcom,ipq9574-pcs"))
        goto fail;

    map = dev_get_regmap(pcs, NULL);
    if (!map)
        goto fail;

    for (i = 0; i < ARRAY_SIZE(controls); i++) {
        struct pcs_eee_control *ctl = &controls[i];

        ret = regmap_read(map, ctl->reg, &ctl->saved);
        if (ret)
            goto fail;
        dev_info(pcs, "EEE lab read %#x = %#x\n", ctl->reg, ctl->saved);
    }

    if (apply) {
        for (i = 0; i < ARRAY_SIZE(controls); i++) {
            const struct pcs_eee_control *ctl = &controls[i];
            unsigned int current_value;

            ret = regmap_update_bits(map, ctl->reg, ctl->mask, ctl->value);
            if (ret)
                goto fail;
            completed++;
            ret = regmap_read(map, ctl->reg, &current_value);
            if (ret)
                goto fail;
            if ((current_value & ctl->mask) != ctl->value) {
                ret = -EIO;
                goto fail;
            }
            dev_info(pcs, "EEE lab set %#x mask %#x = %#x\n",
                     ctl->reg, ctl->mask, current_value);
        }
    }

    device_unlock(pcs);
    return 0;

fail:
    restore_controls();
    device_unlock(pcs);
    put_device(pcs);
    return ret;
}

static void __exit pcs_eee_lab_exit(void)
{
    device_lock(pcs);
    restore_controls();
    device_unlock(pcs);
    put_device(pcs);
}

module_init(pcs_eee_lab_init);
module_exit(pcs_eee_lab_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Beam IPQ9574 EEE diagnostic using the existing locked PCS regmap");
