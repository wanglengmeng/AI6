# 二进制组件清单（39Wrt 自有 + Quectel/MTK 蜂窝栈）

只做清单，不反编译。类型由 `file` 判定，链接库为 ELF `DT_NEEDED`（`readelf -d` 读取）。
激活相关二进制不在此表，见 README 红线一节（仅文件名与位置）。

共 75 个 ELF 组件。

| 路径（rootfs 内） | 大小 (B) | 类型 | 链接库 (DT_NEEDED) |
|---|---:|---|---|
| `/usr/bin/atci_service` | 134728 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libmipc_msg.so, libql_qlog.so, libgcc_s.so.1, libc.so |
| `/usr/bin/atcid` | 137176 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libmipc_msg.so, libuci.so, libql_atcmd.so, libql_qlog.so, libgcc_s.so.1, libc.so |
| `/usr/bin/audio-ctrl-service` | 68168 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libxml2.so.2, libasound.so.2, libmodemafectrl.so, libaudioparamparser.so, libmtk_audio_mixer_ctrl.so, libspeech_drv.so, libgcc_s.so.1, libc.so |
| `/usr/bin/ccci_fsd` | 147280 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libnvram.so, libfile_op.so, libubox.so.20230523, libgcc_s.so.1, libc.so |
| `/usr/bin/ccci_mdinit` | 68096 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libccci.so, libuci.so, libubox.so.20230523, libgcc_s.so.1, libc.so |
| `/usr/bin/ccci_rpcd_com` | 67416 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libccci.so, libuci.so, libubox.so.20230523, libgcc_s.so.1, libc.so |
| `/usr/bin/libmodem-afe-ctrl-server-bin` | 67648 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libasound.so.2, libmodemafectrl.so, libmtk_audio_mixer_ctrl.so, libgcc_s.so.1, libc.so |
| `/usr/bin/mipc_submonitor` | 67680 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libubus.so.20230605, libmipc_msg.so, libubox.so.20230523, libql_at.so, libql_qlog.so, libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/bin/mipc_wan_cli` | 134576 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libubox.so.20230523, libmipc_msg.so, libjson-c.so.5, libuci.so, libubus.so.20230605, libql_at.so, libdtmf_detect.so, libasound.so.2, libgcc_s.so.1, libc.so |
| `/usr/bin/ql_datacall` | 67768 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libubus.so.20230605, libubox.so.20230523, libuci.so, libjson-c.so.5, libmipc_msg.so, libql_qlog.so, libqlnet.so, libqlril.so, libgcc_s.so.1, libc.so |
| `/usr/bin/ql_netd` | 199120 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libubus.so.20230605, libubox.so.20230523, libuci.so, libjson-c.so.5, libmipc_msg.so, libql_qlog.so, libgcc_s.so.1, libc.so |
| `/usr/bin/ql_powerd` | 67400 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libql_qlog.so, libgcc_s.so.1, libc.so |
| `/usr/bin/ql_ril_service` | 463944 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libubus.so.20230605, libubox.so.20230523, libuci.so, libmipc_msg.so, libql_qlog.so, libgcc_s.so.1, libc.so |
| `/usr/bin/ql_tool` | 67480 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libmipc_msg.so, libuci.so, libubus.so.20230605, libubox.so.20230523, libblobmsg_json.so.20230523, libql_qlog.so, libql_speed_monitor.so, libgcc_s.so.1, libc.so |
| `/usr/bin/ql_wifi_sample` | 69000 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libql_wifi_api.so, libgcc_s.so.1, libc.so |
| `/usr/bin/sample_adc` | 67400 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libql_qlog.so, libuci.so, libql_peripheral.so, libgcc_s.so.1, libc.so |
| `/usr/bin/sample_at` | 67400 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libql_qlog.so, libql_mipc.so, libql_at.so, libgcc_s.so.1, libc.so |
| `/usr/bin/sample_datacall` | 67864 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libubus.so.20230605, libubox.so.20230523, libuci.so, libjson-c.so.5, libmipc_msg.so, libqlnet.so, libgcc_s.so.1, libc.so |
| `/usr/bin/sample_eth` | 67400 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libql_qlog.so, libuci.so, libql_peripheral.so, libgcc_s.so.1, libc.so |
| `/usr/bin/sample_gpio_int` | 67400 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libql_qlog.so, libuci.so, libql_peripheral.so, libgcc_s.so.1, libc.so |
| `/usr/bin/sample_gpio_normal` | 67400 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libql_qlog.so, libuci.so, libql_peripheral.so, libgcc_s.so.1, libc.so |
| `/usr/bin/sample_i2c` | 67400 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libql_qlog.so, libuci.so, libql_peripheral.so, libgcc_s.so.1, libc.so |
| `/usr/bin/sample_iaapn` | 67760 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libubus.so.20230605, libubox.so.20230523, libuci.so, libjson-c.so.5, libmipc_msg.so, libqlnet.so, libgcc_s.so.1, libc.so |
| `/usr/bin/sample_spi` | 67400 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libql_qlog.so, libuci.so, libql_peripheral.so, libgcc_s.so.1, libc.so |
| `/usr/bin/sample_uart` | 67400 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libql_qlog.so, libuci.so, libql_peripheral.so, libgcc_s.so.1, libc.so |
| `/usr/bin/speech_daemon` | 67664 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libspeech_dmn.so, libxml2.so.2, libaudioparamparser.so, libsystemlib.so, libstdc++.so.6, libgcc_s.so.1, libc.so |
| `/usr/lib/libmipc_msg.so` | 67824 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libgcc_s.so.1, libc.so |
| `/usr/lib/libmodemafectrl.so` | 67688 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libasound.so.2, libgcc_s.so.1, libc.so |
| `/usr/lib/libql_at.so` | 67328 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libql_qlog.so, libql_mipc.so, libgcc_s.so.1, libc.so |
| `/usr/lib/libql_atcmd.so` | 265120 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libmipc_msg.so, libuci.so, libnvram.so, libfile_op.so, libgnsshal.so, libql_comtools.so, libql_qlog.so, libql_peripheral.so, libcurl.so.4, libcrypto.so.3, libjson-c.so.5, libql_slic.so, libgcc_s.so.1, libc.so |
| `/usr/lib/libql_comtools.so` | 67328 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libgcc_s.so.1, libc.so |
| `/usr/lib/libql_mipc.so` | 67408 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libubus.so.20230605, libmipc_msg.so, libubox.so.20230523, libql_qlog.so, libgcc_s.so.1, libc.so |
| `/usr/lib/libql_peripheral.so` | 71240 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libql_qlog.so, libgcc_s.so.1, libc.so |
| `/usr/lib/libql_qlog.so` | 67328 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libuci.so, libgcc_s.so.1, libc.so |
| `/usr/lib/libql_slic.so` | 285632 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libaudio-ctrl-service-interface.so, libasound.so.2, libmtk_audio_mixer_ctrl.so, libql_qlog.so, libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/lib/libql_speed_monitor.so` | 67328 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libuci.so, libql_qlog.so, libubox.so.20230523, libgcc_s.so.1, libc.so |
| `/usr/lib/libql_wifi_api.so` | 198496 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libuci.so, libnl-tiny.so.1, libgcc_s.so.1, libc.so |
| `/usr/lib/libqlnet.so` | 133056 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libubus.so.20230605, libubox.so.20230523, libuci.so, libmipc_msg.so, libql_qlog.so, libgcc_s.so.1, libc.so |
| `/usr/lib/libqlril.so` | 198616 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libubus.so.20230605, libubox.so.20230523, libuci.so, libmipc_msg.so, libql_qlog.so, libgcc_s.so.1, libc.so |
| `/usr/lib/libqlvoice.so` | 67328 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libubus.so.20230605, libubox.so.20230523, libuci.so, libql_qlog.so, libmipc_msg.so, libgcc_s.so.1, libc.so |
| `/usr/lib/libspeech_dmn.so` | 797896 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libxml2.so.2, libaudioparamparser.so, libsystemlib.so, libjson-c.so.5, libstdc++.so.6, libgcc_s.so.1, libc.so |
| `/usr/lib/libspeech_drv.so` | 67488 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libgcc_s.so.1, libc.so |
| `/usr/lib/libspeechparser_vendor.so` | 134936 | shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libxml2.so.2, libaudioparamparser.so, libsystemlib.so, libjson-c.so.5, libstdc++.so.6, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-api/about` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-api/auxiliary` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-api/calls` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-api/cellular` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-api/device` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-api/history` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libsqlite3.so.0, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-api/messages` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-api/overview` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-api/terminal` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-api/traffic` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-api/usb` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-deviceinfo` | 67320 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libc.so |
| `/usr/libexec/39wrt-fwa-hnat-ctl` | 67400 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-modem-native` | 67512 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libcrypto.so.3, libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-package-scan` | 67400 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libz.so.1, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-sms-native` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-upgrade-scan` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libz.so.1, libgcc_s.so.1, libc.so |
| `/usr/libexec/39wrt-fwa-voicemail-api` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/libexec/ql-ims-reconcile` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libmipc_msg.so, libgcc_s.so.1, libc.so |
| `/usr/libexec/ql-sim-watch` | 67400 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libuci.so, libubox.so.20230523, libgcc_s.so.1, libc.so |
| `/usr/sbin/39wrt-fwa-auxiliary` | 67512 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/sbin/39wrt-fwa-call-audio` | 67408 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libgcc_s.so.1, libc.so |
| `/usr/sbin/39wrt-fwa-history` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libsqlite3.so.0, libgcc_s.so.1, libc.so |
| `/usr/sbin/39wrt-fwa-overview` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/sbin/39wrt-fwa-sms` | 67472 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/sbin/39wrt-fwa-terminal` | 67408 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/sbin/39wrt-fwa-trafficd` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | liblua.so.5.1.5, libgcc_s.so.1, libc.so |
| `/usr/sbin/39wrt-fwa-voice` | 67408 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/sbin/39wrt-fwa-voicemail` | 67408 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libgcc_s.so.1, libc.so |
| `/usr/sbin/39wrt-imei` | 67400 | pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libjson-c.so.5, libgcc_s.so.1, libc.so |
| `/usr/sbin/39wrt-reset` | 67480 | executable, ARM aarch64, version 1 (SYSV), dynamically linked, stripped | libgcc_s.so.1, libc.so |
| `/usr/sbin/39wrt-speedtest` | 5697432 | executable, ARM aarch64, version 1 (SYSV), statically linked, Go BuildID=1727094886, stripped | — |
