# GitHub API practice: top 50 R repositories

A small exercise in pulling data from the GitHub REST API with R. I pulled the 50 most-starred R repositories, counted the contributors to each one, checked the data at each step, and made one chart.

Data pulled on December 2, 2026. GitHub numbers change every day, so a rerun will give slightly different results.

## What the script does

1. Checks the API rate limit to make sure the token works.
2. Searches for repositories with `language:R`, sorted by stars. It asks for 25 results per page and pulls 2 pages, so 50 repositories in total.
3. For each repository, asks the contributors endpoint for 1 result per page. The `Link` header then says which page is the last one, and that page number equals the number of contributors. This takes one request per repository instead of downloading the whole contributor list.
4. Merges the two tables by repository name and adds repository age and stars per year.
5. Saves a CSV and a scatter plot.

## Checks

| Check | Result |
|---|---|
| Repositories pulled | 50 |
| Duplicate repositories across the two pages | 0 |
| Repositories with a missing contributor count | 0 |
| Rows before and after the merge | 50 and 50 |

I check for duplicates because search rankings can shift between two page requests. The same repository could show up twice, or one could get skipped.

## What I found

![Stars vs. contributors](output/stars_vs_contributors.png)

- The list mixes two kinds of repositories. Packages like ggplot2 (355 contributors, 7,031 stars) and dplyr (278 contributors) are built by large groups. Many others are course materials or curated lists kept by one person. Richard McElreath's Statistical Rethinking course gets a new repository each year, and each one has a single contributor.
- The most-starred repository in the sample, cxli233/FriendsDontLetFriends (7,227 stars), has one contributor.
- So stars alone don't tell you how much software work went into a repository. A one-person list of tips can get as many stars as a package written by hundreds of people.

## Limitations

- This is the top 50 only. Every repository here has between about 1,450 and 7,250 stars, so the chart says nothing about how stars and contributors relate across all R repositories.
- "Language: R" is GitHub's automatic label for the main language of a repository. Some repositories on the list are collections of links or teaching notes, not software.
- The contributor count only includes people whose commits are linked to a GitHub account. People who opened issues, reviewed code, or committed under an unlinked email aren't counted. GitHub's documentation also says only the first 500 author email addresses in a repository are linked to GitHub users. The largest count here is 355, so this sample doesn't hit that limit, but bigger repositories could.
- Stars show attention, not use. Download counts (for example from CRAN) would be a better measure of use.

## How to rerun

1. Create a GitHub personal access token with read-only access to public repositories.
2. Add it to your user-level `.Renviron` file as `GITHUB_PAT=...` (`usethis::edit_r_environ()` opens it). Keep the token out of the code and out of the repository.
3. Install the packages: `install.packages(c("httr2", "dplyr", "readr", "ggplot2"))`
4. Run `github_api_practice.R` (R 4.1 or later). It makes about 53 API requests and takes a minute or two.

## Files

- `github_api_practice.R`: the script
- `output/r_repos.csv`: the data (50 rows)
- `output/stars_vs_contributors.png`: the chart
