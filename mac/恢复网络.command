#!/bin/bash
# 网络异常时的手动恢复: 还原系统代理 + 关闭指向死端口的代理设置
cd "$(dirname "$0")" || exit 1
python3 watchdog.py --repair-network
read -r -p "按回车键关闭..." _