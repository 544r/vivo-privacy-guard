#!/system/bin/sh
# 停止 com.bbk.cloud 并清空其遥测事件表（不保留备份）
D=/data/data/com.bbk.cloud/databases

[ -d "$D" ] || { echo "com.bbk.cloud 数据目录不存在"; exit 1; }

am force-stop com.bbk.cloud >/dev/null 2>&1
sleep 1

total=0
for db in DataReportDB.db SingleEventDB.db MonitorEventDB.db SelfData.db; do
  [ -f "$D/$db" ] || continue
  for t in $(sqlite3 -readonly "$D/$db" ".tables" 2>/dev/null | tr ' ' '\n' | grep '^event_'); do
    n=$(sqlite3 -readonly "$D/$db" "select count(*) from $t;" 2>/dev/null)
    total=$((total + ${n:-0}))
    sqlite3 "$D/$db" "delete from $t;" 2>/dev/null
  done
done

left=0
for db in DataReportDB.db SingleEventDB.db MonitorEventDB.db SelfData.db; do
  [ -f "$D/$db" ] || continue
  for t in $(sqlite3 -readonly "$D/$db" ".tables" 2>/dev/null | tr ' ' '\n' | grep '^event_'); do
    n=$(sqlite3 -readonly "$D/$db" "select count(*) from $t;" 2>/dev/null)
    left=$((left + ${n:-0}))
  done
done

echo "已停止 com.bbk.cloud"
echo "cleared=$total left=$left"

# 退出码：只有还有残留才算失败；否则明确返回 0
if [ "$left" -gt 0 ]; then
  exit 2
fi
exit 0