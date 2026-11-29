# BE7000 NAND. Flow-affinity candidate

This branch builds an experimental NAND image for the Xiaomi BE7000 with the
stock bootloader. It uses GPL-licensed OpenWrt from the Quarx2k release commit
`e4cc90e1253faecc5ff29d1187ae1808ea404f04`. The feed commits are pinned to
snapshots around the release date. The build differs from that release in the
choice of the EDMA transmit queue and in its build provenance.

The firmware revision identifies the candidate commit. The router uses the
base release's signed package feed, and CI checks that its kernel APK version
matches that release's kernel ABI.

The released driver chooses a TX queue from the running CPU. The candidate
chooses it from the packet flow hash. The aim is to preserve order inside each
flow while using multiple queues for independent flows.

Acceptance on the same RC06 device and cabling requires all of the following.

- Stock rollback and settings backup verified before installation.
- Same 2.5 GbE WAN, 1 GbE Ethernet client and active hardware NAT.
- Repeated downstream WAN tests at 935 Mbit/s or more, with per-run p95 RTT
  within 10 ms. Compare with the recorded Quarx baseline and run sustained
  downstream and bidirectional tests.
- Local Ethernet in both directions with one and four TCP streams. Compare
  retransmissions per GiB and useful bandwidth against unchanged Quarx.
- DHCP, DNS, LuCI, reboot recovery, both Wi-Fi bands and rollback checked on
  hardware. Check the 2.5 GbE throughput ceiling with a matching client.

Artifacts are test candidates until the hardware checks pass. The
countermeasure for Beam issue 24 is evaluated separately because the source
of its downstream delay has not been established.
