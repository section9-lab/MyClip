## header
上一批已成功保存
jobID={{jobID}} · agent={{agent}}
完成时间：{{completedAt}}

## range
资料时间：{{start}} 至 {{end}}

## source-ids
sourceIDs：{{sourceIDs}}

## result
结果：更新 {{changedCount}} 个文件，删除 {{deletedCount}} 个文件。以磁盘现状为准。

## updated
更新：{{path}}

## omitted
其余文件路径已省略。

## mandatory-header
必须先处理（否则写入会被回退）：

## row
- {{text}}

## hints-header
整理提示（软性检查，按需处理，不要为此改写无关内容）：

## hints-omitted
- 其余提示已省略。

## rolled-back
上一批写入 {{path}} 超过上限，已恢复上一版；先整理该页（对话经过移入 Daily，只留结论），仍然过长再按主题拆分，然后根据上面的 sourceIDs 补写相关内容

## invalid-file
{{path}} 无效，未被索引：修到 {{maxBodyKB}} KB 以内且正文非空。过长的先整理，把对话经过移入对应日期的 Daily 并互链，页面只留当前状态、已确认决定、关键背景；仍超过再按主题拆分，新页面写入 Wiki 对应目录并从原页链接

## must-split
{{path}} 接近 {{maxBodyKB}} KB 上限：先整理，把对话经过移入对应日期的 Daily 并互链，页面按固定结构只留当前状态、已确认决定、关键背景；整理后仍超过 {{threeQuartersKB}} KB 再按主题拆分
