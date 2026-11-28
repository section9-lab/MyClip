## sensitive
疑似保存了验证码或密钥，改成不含具体值的描述（例如“收到登录验证码”）：{{list}}

## expired
当前状态里的事件时间已过，按后续证据更新结果，没有证据时移出当前状态，历史保留在对应 Daily 或项目页：{{list}}

## unknown-citations
引用了没有记录的截图 ID（多为抄错），核对后改成本批或已有记忆里真实的 ID，找不到依据就删掉该引用：{{list}}

## broken-links
断链（目标不存在，需修正或建页）：{{list}}

## unlinked-mentions
提到已有页面但未加链接：{{list}}

## candidate-entities
多处提到但没有页面的名词，有充分依据时考虑建 Wiki 页：{{list}}

## oversized
过长文件（先整理再追加：把对话经过移入对应 Daily 并互链，页面按固定结构只留当前结论）：{{list}}

## hubs
被大量页面链接的枢纽页：按工作线拆成子页 Wiki/Projects/名称/主题.md，原页只留概览、当前状态和子页导航，再把各处链接改到最具体的子页或 #小节：{{list}}

## long-lines
超过 {{excerptLimit}} 字的行会在检索片段里被截断，拆成每行一件事（不含链接和来源约 120 字以内），链接与来源跟着各自的事实：{{list}}

## misfiled
外部内容或浏览记录放在了实体目录，移到 Wiki/Reading 并链接其中提到的实体页：{{list}}
