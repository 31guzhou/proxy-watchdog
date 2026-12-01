#!/bin/bash
# 启动看门狗(前台运行, 这个窗口就是看门狗的控制台)
cd "$(dirname "$0")" || exit 1
exec python3 watchdog.py