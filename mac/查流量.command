#!/bin/bash
# 查看本机记账流量(经看门狗中转的字节, 不是机场账号总额)
cd "$(dirname "$0")" || exit 1
python3 watchdog.py --traffic
read -r -p "按回车键关闭..." _