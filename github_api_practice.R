# GitHub API 小练习
# 目标：抓 50 个 star 最多的 R 语言仓库，查每个仓库的贡献者人数，
#       整理成一张表 + 一张图，并记录每一步的核对结果。
# 需要：R 4.1 以上（用到了 |> 管道），以及下面四个包。
# 第一次运行前：install.packages(c("httr2", "dplyr", "readr", "ggplot2"))

library(httr2)
library(dplyr)
library(readr)
library(ggplot2)

# ---------------------------------------------------------------
# 第 0 步：token
# 不带 token 每小时只能请求 60 次，带 token 是 5000 次。
# 在 GitHub 网页 Settings > Developer settings > Personal access tokens
# 建一个 fine-grained token，只要 public repositories 的只读权限就够。
# 然后在 R 里运行 usethis::edit_r_environ()，加一行：
#   GITHUB_PAT=你的token
# 保存后重启 R。token 绝对不要写进代码，也不要传到 GitHub 上。
# ---------------------------------------------------------------
token <- Sys.getenv("GITHUB_PAT")
if (token == "") stop("没找到 GITHUB_PAT，先按第 0 步设置 token。")

# 所有请求共用的设置：网址前缀、请求头、token
gh_request <- function(path) {
  request("https://api.github.com") |>
    req_url_path_append(path) |>
    req_headers(
      Accept = "application/vnd.github+json",
      `X-GitHub-Api-Version` = "2022-11-28"
    ) |>
    req_auth_bearer_token(token) |>
    req_error(is_error = function(resp) FALSE)  # 出错时不中断，自己看状态码
}

# ---------------------------------------------------------------
# 第 1 步：先看额度，确认 token 能用
# ---------------------------------------------------------------
rl <- gh_request("rate_limit") |> req_perform()
cat("状态码：", resp_status(rl), "\n")
rl_body <- resp_body_json(rl)
cat("core 额度剩余：", rl_body$resources$core$remaining, "\n")
cat("search 额度剩余：", rl_body$resources$search$remaining, "\n")

# ---------------------------------------------------------------
# 第 2 步：搜索仓库，练习翻页
# 每页 25 条，翻 2 页，一共 50 条。
# ---------------------------------------------------------------
per_page <- 25
n_pages  <- 2
pages <- list()

for (p in 1:n_pages) {
  resp <- gh_request("search/repositories") |>
    req_url_query(q = "language:R", sort = "stars", order = "desc",
                  per_page = per_page, page = p) |>
    req_perform()

  if (resp_status(resp) != 200) stop("第 ", p, " 页请求失败，状态码 ", resp_status(resp))

  items <- resp_body_json(resp, simplifyVector = TRUE)$items
  pages[[p]] <- tibble(
    full_name   = items$full_name,
    stars       = items$stargazers_count,
    forks       = items$forks_count,
    open_issues = items$open_issues_count,
    created_at  = items$created_at,
    pushed_at   = items$pushed_at,
    description = items$description
  )
  cat("第", p, "页拿到", nrow(pages[[p]]), "条\n")
  Sys.sleep(1)
}

repos <- bind_rows(pages)

# 核对 1：行数对不对，有没有重复
# （两次翻页之间排名可能变动，同一个仓库可能出现两次，或者有一个被挤掉）
cat("仓库总数：", nrow(repos), "\n")
cat("重复的仓库：", sum(duplicated(repos$full_name)), "\n")

# ---------------------------------------------------------------
# 第 3 步：查每个仓库的贡献者人数
# 小技巧：每页只要 1 条（per_page=1），然后看响应头里的 Link。
# Link 里 rel="last" 那一页的页码，就等于总条数。
# 这样每个仓库只要请求 1 次，不用把几百个贡献者全下载下来。
# ---------------------------------------------------------------
count_contributors <- function(full_name) {
  resp <- gh_request(paste0("repos/", full_name, "/contributors")) |>
    req_url_query(per_page = 1) |>
    req_perform()

  status <- resp_status(resp)
  if (status == 204) return(0L)            # 空仓库，没有贡献者
  if (status != 200) return(NA_integer_)   # 其他问题（比如仓库太大，API 不给列）

  link <- resp_header(resp, "link")
  if (is.null(link) || !grepl('rel="last"', link)) {
    # 没有 last 链接，说明只有 1 页，也就是 0 或 1 个人
    return(length(resp_body_json(resp)))
  }
  as.integer(sub('.*[?&]page=([0-9]+)>; rel="last".*', "\\1", link))
}

contrib <- tibble(full_name = repos$full_name, contributors = NA_integer_)
for (i in seq_len(nrow(contrib))) {
  contrib$contributors[i] <- count_contributors(contrib$full_name[i])
  cat(i, "/", nrow(contrib), contrib$full_name[i], "->", contrib$contributors[i], "\n")
  Sys.sleep(0.5)
}

# 核对 2：有多少仓库没查到人数
cat("贡献者人数缺失：", sum(is.na(contrib$contributors)), "\n")

# ---------------------------------------------------------------
# 第 4 步：合并、算新变量
# ---------------------------------------------------------------
n_before <- nrow(repos)
df <- repos |>
  left_join(contrib, by = "full_name") |>
  mutate(
    created_at     = as.POSIXct(created_at, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    pushed_at      = as.POSIXct(pushed_at,  format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
    age_years      = as.numeric(difftime(Sys.time(), created_at, units = "days")) / 365.25,
    stars_per_year = stars / age_years
  )

# 核对 3：合并前后行数必须一样，不一样说明键有重复
cat("合并前", n_before, "行，合并后", nrow(df), "行\n")
stopifnot(nrow(df) == n_before)

# 描述性统计
df |>
  summarise(
    n                   = n(),
    median_stars        = median(stars),
    median_contributors = median(contributors, na.rm = TRUE),
    max_contributors    = max(contributors, na.rm = TRUE),
    median_age_years    = median(age_years)
  ) |>
  print()

# ---------------------------------------------------------------
# 第 5 步：存表、画图
# ---------------------------------------------------------------
dir.create("output", showWarnings = FALSE)
write_csv(df, "output/r_repos.csv")

plot_df <- df |> filter(!is.na(contributors), contributors > 0)
cat("画图用了", nrow(plot_df), "个仓库（去掉了人数缺失或为 0 的）\n")

p <- ggplot(plot_df, aes(x = contributors, y = stars)) +
  geom_point(size = 2, alpha = 0.7, colour = "#2F6DB5") +
  scale_x_log10() +
  scale_y_log10() +
  labs(
    title    = "Top 50 R repositories on GitHub",
    subtitle = "Stars vs. number of contributors (log scales)",
    x = "Contributors", y = "Stars",
    caption = paste("Source: GitHub REST API, pulled", Sys.Date())
  ) +
  theme_minimal(base_size = 12)

ggsave("output/stars_vs_contributors.png", p, width = 7, height = 5, dpi = 200)
cat("完成：output/r_repos.csv 和 output/stars_vs_contributors.png\n")
