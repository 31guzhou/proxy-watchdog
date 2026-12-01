#!/bin/bash
# 停止看门狗并还原系统代理
cd "$(dirname "$0")" || exit 1
python3 watchdog.py --stop
read -r -p "按回车键关闭..." _