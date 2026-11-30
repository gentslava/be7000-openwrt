// SPDX-License-Identifier: GPL-2.0-only
#include <linux/bitops.h>
#include <linux/device.h>
#include <linux/init.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/regmap.h>

#define PCS3_MII_CTRL 0x1c0000
#define PCS3_AN_CTRL 0x1c8001
#define PCS3_AN_STATUS 0x1c8002
#define PCS3_MII_DIG_CTRL 0x1c8000
#define PCS_AN_ENABLE BIT(12)
#define PCS_AN_RESTART BIT(9)

static bool restart;
module_param(restart, bool, 0400);

static bool retain_1g;
module_param(retain_1g, bool, 0400);

static int __init be7000_pcs_probe_init(void)
{
	struct device *dev;
	struct regmap *map;
	unsigned int ctrl, stat, an, dig;
	int err = -ENODEV;

	if (!of_machine_is_compatible("xiaomi,be7000"))
		return err;

	dev = bus_find_device_by_name(&platform_bus_type, NULL, "7a00000.ethernet-pcs");
	if (!dev)
		return err;
	map = dev_get_regmap(dev, NULL);
	if (!map)
		goto out;

	err = regmap_read(map, PCS3_MII_CTRL, &ctrl);
	if (err)
		goto out;
	err = regmap_read(map, PCS3_AN_CTRL, &an);
	if (err)
		goto out;
	err = regmap_read(map, PCS3_AN_STATUS, &stat);
	if (err)
		goto out;
	err = regmap_read(map, PCS3_MII_DIG_CTRL, &dig);
	if (err)
		goto out;

	dev_info(dev, "LAN3 test before: ctrl=%#06x an=%#06x stat=%#06x dig=%#06x restart=%d\n",
		 ctrl, an, stat, dig, restart);

	if (retain_1g) {
		const unsigned int speed_mask = BIT(13) | BIT(6) | BIT(5);

		if ((ctrl & speed_mask) != (BIT(13) | BIT(6))) {
			err = -EINVAL;
			goto out;
		}
		err = regmap_update_bits(map, PCS3_MII_CTRL, speed_mask, BIT(6));
		if (err)
			goto out;
		dev_info(dev, "LAN3 test restored PCS3 1G speed bits\n");
	}

	if (restart) {
		if (!(ctrl & PCS_AN_ENABLE)) {
			err = -EINVAL;
			goto out;
		}

		err = regmap_write_bits(map, PCS3_MII_CTRL, PCS_AN_RESTART,
					PCS_AN_RESTART);
		if (!err)
			dev_info(dev, "LAN3 test restarted in-band AN on PCS3\n");
	}
out:
	put_device(dev);
	return err;
}

static void __exit be7000_pcs_probe_exit(void) {}

module_init(be7000_pcs_probe_init);
module_exit(be7000_pcs_probe_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Read or restart only the BE7000 LAN3 SoC PCS lane");
