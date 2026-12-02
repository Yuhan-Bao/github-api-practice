# GitHub API practice
# Goal: pull the 50 most-starred R repositories, count the contributors
#       to each one, build one table and one chart, and log a check at each step.
# Needs R 4.1 or later (uses the |> pipe) and the four packages below.
# Before the first run: install.packages(c("httr2", "dplyr", "readr", "ggplot2"))

library(httr2)
library(dplyr)
library(readr)
library(ggplot2)

# ---------------------------------------------------------------
# Step 0: token
# Without a token the API allows 60 requests per hour; with one, 5,000.
# Create a fine-grained personal access token with read-only access to
# public repositories, then run usethis::edit_r_environ() and add:
#   GITHUB_PAT=your_token
# Save and restart R. Never put the token in the code or in the repository.
# ---------------------------------------------------------------
token <- Sys.getenv("GITHUB_PAT")
if (token == "") stop("GITHUB_PAT not found. Set up the token first (see Step 0).")

# Shared settings for every request: base URL, headers, token
gh_request <- function(path) {
  request("https://api.github.com") |>
    req_url_path_append(path) |>
    req_headers(
      Accept = "application/vnd.github+json",
      `X-GitHub-Api-Version` = "2022-11-28"
    ) |>
    req_auth_bearer_token(token) |>
    req_error(is_error = function(resp) FALSE)  # don't stop on errors; check the status code instead
}

# ---------------------------------------------------------------
# Step 1: check the rate limit to make sure the token works
# ---------------------------------------------------------------
rl <- gh_request("rate_limit") |> req_perform()
cat("Status code:", resp_status(rl), "\n")
rl_body <- resp_body_json(rl)
cat("Core requests left:", rl_body$resources$core$remaining, "\n")
cat("Search requests left:", rl_body$resources$search$remaining, "\n")

# ---------------------------------------------------------------
# Step 2: search repositories, with pagination
# 25 results per page, 2 pages, 50 in total.
# ---------------------------------------------------------------
per_page <- 25
n_pages  <- 2
pages <- list()

for (p in 1:n_pages) {
  resp <- gh_request("search/repositories") |>
    req_url_query(q = "language:R", sort = "stars", order = "desc",
                  per_page = per_page, page = p) |>
    req_perform()

  if (resp_status(resp) != 200) stop("Page ", p, " failed with status code ", resp_status(resp))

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
  cat("Page", p, "returned", nrow(pages[[p]]), "rows\n")
  Sys.sleep(1)
}

repos <- bind_rows(pages)

# Check 1: row count and duplicates
# (rankings can shift between the two page requests, so a repository
#  could show up twice, or one could be skipped)
cat("Repositories:", nrow(repos), "\n")
cat("Duplicates:", sum(duplicated(repos$full_name)), "\n")

# ---------------------------------------------------------------
# Step 3: count contributors for each repository
# Trick: ask for 1 contributor per page (per_page=1), then read the Link header.
# The page number of rel="last" equals the total number of contributors.
# One request per repository, instead of downloading every contributor.
# ---------------------------------------------------------------
count_contributors <- function(full_name) {
  resp <- gh_request(paste0("repos/", full_name, "/contributors")) |>
    req_url_query(per_page = 1) |>
    req_perform()

  status <- resp_status(resp)
  if (status == 204) return(0L)            # empty repository, no contributors
  if (status != 200) return(NA_integer_)   # other problems (e.g. repository too large for the API to list)

  link <- resp_header(resp, "link")
  if (is.null(link) || !grepl('rel="last"', link)) {
    # no "last" link means there is only one page: 0 or 1 contributor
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

# Check 2: how many repositories have no contributor count
cat("Missing contributor counts:", sum(is.na(contrib$contributors)), "\n")

# ---------------------------------------------------------------
# Step 4: merge and add new variables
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

# Check 3: the merge must not change the row count; if it does, the key has duplicates
cat("Rows before merge:", n_before, "| after merge:", nrow(df), "\n")
stopifnot(nrow(df) == n_before)

# Descriptive statistics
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
# Step 5: save the table and the chart
# ---------------------------------------------------------------
dir.create("output", showWarnings = FALSE)
write_csv(df, "output/r_repos.csv")

plot_df <- df |> filter(!is.na(contributors), contributors > 0)
cat("Chart uses", nrow(plot_df), "repositories (dropped missing or zero counts)\n")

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
cat("Done: output/r_repos.csv and output/stars_vs_contributors.png\n")
