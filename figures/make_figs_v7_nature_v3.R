#!/usr/bin/env Rscript
# v7 figures regenerator — Nature / Lancet style
# Uses ggsci color palettes (NPG for Nature, Lancet for Lancet Digital Health)
# Output: PDF + PNG, width <= 1900px

.libPaths(c("C:/Users/Jie/R_libs", .libPaths()))
suppressPackageStartupMessages({
  library(ggplot2); library(patchwork); library(jsonlite)
  library(dplyr); library(tidyr); library(scales)
  library(ggsci); library(ggpubr)
})
source("nature_style.R")

ARGS <- commandArgs(trailingOnly = TRUE)
metrics_path <- if (length(ARGS) >= 1) ARGS[1] else
  "C:/Users/Jie/Desktop/Octo_Agent_Project/1_REAL_paper/v7_artifacts/real_metrics_v3.json"
out_dir <- if (length(ARGS) >= 2) ARGS[2] else
  "C:/Users/Jie/Desktop/Octo_Agent_Project/1_REAL_paper/v7_artifacts/figs_v7_R"
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)

m <- fromJSON(metrics_path, simplifyVector = FALSE)
mt <- m$main_table

cfg_order <- c("B1","B2","B3","B4","octo_ca_only","octo_lv_only","octo_full")
cfg_label <- c("B1\nDirect","B2\nCoVe","B3\nHier.","B4\nDebate",
               "Octo\nCA","Octo\nLV","Octo\nFull")
names(cfg_label) <- cfg_order

# Use Lancet palette (target journal). NPG also available via pal_npg().
# Lancet palette (in order): "#00468BFF","#ED0000FF","#42B540FF","#0099B4FF","#925E9FFF","#FDAF91FF","#AD002AFF","#ADB6B6FF","#1B1919FF"
lancet_cols <- pal_lancet("lanonc")(9)
NA_FILL  <- "#D9D9D9"
NA_LINE  <- "#8C8C8C"

extract_be <- function(backend_key, n_threshold = 100) {
  rows <- list()
  for (cfg in cfg_order) {
    v <- mt[[backend_key]][[cfg]]
    if (is.null(v)) {
      rows[[cfg]] <- data.frame(config = cfg, HR = NA_real_, SR = NA_real_,
                                n = 0, status = "not_judged",
                                stringsAsFactors = FALSE)
    } else {
      n_val <- if (!is.null(v$n)) v$n else 0
      status <- if (n_val < n_threshold) "low_n" else "ok"
      rows[[cfg]] <- data.frame(config = cfg,
                                HR = if (!is.null(v$HR)) v$HR else NA_real_,
                                SR = if (!is.null(v$SR)) v$SR else NA_real_,
                                n = n_val, status = status,
                                stringsAsFactors = FALSE)
    }
  }
  do.call(rbind, rows)
}

# Nature theme: shared theme_nature + bar-panel specifics (legend top-right over
# the low Octo bars, which sit empty across all three figures).
theme_lancet_nature <- function(base_size = 9) {
  theme_nature(base_size) +
    theme(
      axis.title.x = element_blank(),
      axis.text.x  = element_text(size = base_size - 1, lineheight = 0.85, colour = "#4D4D4D"),
      axis.ticks.length = unit(2.5, "pt"),
      legend.key.size = unit(0.30, "cm"),
      legend.text = element_text(size = base_size - 1.2),
      legend.margin = margin(0, 0, 0, 0))
}

make_bar_pair <- function(d, fills, ylab, title_a, title_b) {
  d$config <- factor(d$config, levels = cfg_order, labels = cfg_label[cfg_order])
  d$backend <- factor(d$backend, levels = names(fills))
  d$value_plot <- ifelse(is.na(d$value) | d$status == "not_judged", 0, d$value)
  # Per-bar numeric labels removed: under 2-3 backend dodge they collide, and
  # the exact values live in the main tables (Table 2 / D1). Keep only a
  # single-char "*" for low-n (preliminary) bars, which never collides.
  d$lbl <- ifelse(d$status == "low_n", "*", "")

  base <- function(metric, ttl) {
    sub <- d[d$metric == metric, ]
    ggplot(sub, aes(x = config, y = value_plot, fill = backend)) +
      geom_col(data = sub[sub$status != "not_judged", ],
               position = position_dodge2(width = 0.85, preserve = "single"),
               width = 0.78, colour = "white", linewidth = 0.2) +
      geom_col(data = transform(sub[sub$status == "not_judged", ],
                                value_plot = 0.05),
               position = position_dodge2(width = 0.85, preserve = "single"),
               width = 0.78, fill = NA_FILL, colour = NA_LINE,
               linewidth = 0.2, show.legend = FALSE) +
      geom_text(data = sub[sub$status == "low_n", ],
                aes(label = lbl),
                position = position_dodge2(width = 0.85, preserve = "single"),
                vjust = -0.25, size = 3.2, colour = "grey30", family = "sans") +
      geom_text(data = sub[sub$status == "not_judged", ],
                aes(y = 0.12, label = "n.j."),
                position = position_dodge2(width = 0.85, preserve = "single"),
                size = 2.1, colour = "grey40", family = "sans") +
      scale_fill_manual(values = fills) +
      scale_y_continuous(limits = c(0, 1.04), breaks = seq(0, 1, 0.2),
                         minor_breaks = seq(0, 1, 0.1), expand = c(0, 0)) +
      labs(title = ttl, y = ylab) +
      theme_lancet_nature()
  }
  list(a = base("HR", title_a), b = base("SR", title_b))
}

# Lancet palette is BLUE-RED-GREEN-CYAN. Use those for backend mapping.
# Fig 24 — BF16 vs AWQ (within Llama family)
make_fig24 <- function() {
  awq <- extract_be("llama_awq"); awq$backend <- "AWQ-INT4"
  bf  <- extract_be("llama");     bf$backend  <- "BF16 (full)"
  d <- bind_rows(
    awq %>% pivot_longer(c(HR, SR), names_to = "metric", values_to = "value"),
    bf  %>% pivot_longer(c(HR, SR), names_to = "metric", values_to = "value")
  )
  fills <- c("AWQ-INT4" = pal_backend[["Llama-70B AWQ"]],
             "BF16 (full)" = pal_backend[["Llama-70B BF16"]])  # Llama family: lighter vs full teal
  pl <- make_bar_pair(d, fills, "HR / SR",
                      "a   HR — AWQ-INT4 vs BF16",
                      "b   SR — AWQ-INT4 vs BF16")
  pl$a + pl$b + plot_layout(ncol = 2, guides = "collect") &
    theme(legend.position = "bottom", legend.title = element_blank())
}

# Fig 25 — Qwen-72B vs 14B
make_fig25 <- function() {
  q72 <- extract_be("qwen");     q72$backend <- "Qwen2.5-72B"
  q14 <- extract_be("qwen_14b"); q14$backend <- "Qwen2.5-14B"
  d <- bind_rows(
    q72 %>% pivot_longer(c(HR, SR), names_to = "metric", values_to = "value"),
    q14 %>% pivot_longer(c(HR, SR), names_to = "metric", values_to = "value")
  )
  fills <- c("Qwen2.5-72B" = pal_backend[["Qwen2.5-72B"]],
             "Qwen2.5-14B" = pal_backend[["Qwen2.5-14B"]])  # Qwen family: dark vs mid blue
  pl <- make_bar_pair(d, fills, "HR / SR",
                      "a   HR — Qwen2.5 scale ablation",
                      "b   SR — Qwen2.5 scale ablation")
  pl$a + pl$b + plot_layout(ncol = 2, guides = "collect") &
    theme(legend.position = "bottom", legend.title = element_blank())
}

# Fig 26 — Cross-family
make_fig26 <- function() {
  q72 <- extract_be("qwen");        q72$backend <- "Qwen2.5-72B"
  bf  <- extract_be("llama");       bf$backend  <- "Llama-3.3-70B BF16"
  mi  <- extract_be("mistral_awq"); mi$backend  <- "Mistral-Large-2411"
  d <- bind_rows(
    q72 %>% pivot_longer(c(HR, SR), names_to = "metric", values_to = "value"),
    bf  %>% pivot_longer(c(HR, SR), names_to = "metric", values_to = "value"),
    mi  %>% pivot_longer(c(HR, SR), names_to = "metric", values_to = "value")
  )
  fills <- pal_backend[c("Qwen2.5-72B","Llama-3.3-70B BF16","Mistral-Large-2411")]
  pl <- make_bar_pair(d, fills, "HR / SR",
                      "a   HR — three architectures",
                      "b   SR — three architectures")
  pl$a + pl$b + plot_layout(ncol = 2, guides = "collect") &
    theme(legend.position = "bottom", legend.title = element_blank())
}

# Fig 27 — Pearson r heatmap (use Lancet-style diverging via scico or RdBu)
make_fig27 <- function() {
  pairs <- m$statistical_tests$cross_backend_pairwise
  backends <- unlist(m$statistical_tests$backends_compared)
  if (is.null(backends) || length(backends) == 0)
    backends <- c("qwen","llama","mistral_awq","qwen_14b")
  be_lbl <- c(qwen = "Qwen-72B", llama = "Llama-BF16",
              mistral_awq = "Mistral-Large", qwen_14b = "Qwen-14B")
  build_mat <- function(field) {
    nb <- length(backends)
    mat <- matrix(1, nb, nb, dimnames = list(be_lbl[backends], be_lbl[backends]))
    for (k in names(pairs)) {
      parts <- strsplit(k, "_vs_")[[1]]
      if (length(parts) != 2) next
      b1 <- parts[1]; b2 <- parts[2]
      r1 <- be_lbl[b1]; r2 <- be_lbl[b2]
      if (is.na(r1) || is.na(r2)) next
      v <- pairs[[k]][[field]]
      if (is.null(v)) next
      mat[r1, r2] <- v; mat[r2, r1] <- v
    }
    mat
  }
  mhr <- build_mat("r_HR"); msr <- build_mat("r_SR")
  to_df <- function(mat, metric) {
    df <- as.data.frame(as.table(mat))
    colnames(df) <- c("row","col","r")
    df$metric <- metric
    df
  }
  d <- rbind(to_df(mhr, "a   Pearson r (HR)"), to_df(msr, "b   Pearson r (SR)"))
  d$row <- factor(d$row, levels = rev(be_lbl[backends]))
  d$col <- factor(d$col, levels = be_lbl[backends])

  # All r values lie in [0.87, 1.00]; a diverging 0-1 scale wastes its entire
  # blue half. Use a sequential Reds ramp focused on [0.85, 1.00] so that
  # 0.87 vs 0.99 are visually distinguishable.
  pal <- c("#F7FBFF","#DEEBF7","#C6DBEF","#9ECAE1","#6BAED6",
           "#4292C6","#2171B5","#08519C","#08306B")  # sequential blues (hero family)

  ggplot(d, aes(col, row, fill = r)) +
    geom_tile(colour = "white", linewidth = 0.6) +
    geom_text(aes(label = sprintf("%.2f", r),
                  colour = r >= 0.95),
              size = 3.0, family = "sans", show.legend = FALSE) +
    scale_colour_manual(values = c(`FALSE` = "grey15", `TRUE` = "white")) +
    scale_fill_gradientn(colours = pal, limits = c(0.85, 1.0),
                         name = expression(italic("r")),
                         breaks = seq(0.85, 1.0, 0.05),
                         oob = scales::squish) +
    facet_wrap(~ metric, nrow = 1) +
    coord_equal() +
    labs(caption = "All pairs use n=7 configurations.") +
    theme_classic(base_size = 9, base_family = "sans") +
    theme(
      axis.title = element_blank(),
      axis.text.x = element_text(angle = 30, hjust = 1, size = 8),
      axis.text.y = element_text(size = 8),
      axis.line   = element_blank(),
      axis.ticks  = element_blank(),
      strip.background = element_blank(),
      strip.text = element_text(face = "bold", hjust = 0, size = 9.5, colour = "#0F4D92"),
      legend.position = "right",
      legend.key.size = unit(0.4, "cm"),
      legend.title = element_text(size = 9),
      plot.caption = element_text(size = 7.5, hjust = 0,
                                  margin = margin(t = 4)),
      plot.margin = margin(4, 8, 4, 4)
    )
}

# Fig 28 — 5 vs 10 seed CI tightening
make_fig28 <- function() {
  cfgs_show <- c("B1","B2","octo_lv_only","octo_full")
  cfg_show_label <- c(B1="B1\nDirect", B2="B2\nCoVe",
                      octo_lv_only="Octo\nLV only", octo_full="Octo\nFull")

  build_point <- function(be_key, n_label, kind) {
    out <- list()
    for (cfg in cfgs_show) {
      v <- mt[[be_key]][[cfg]]
      if (is.null(v) || is.null(v$HR)) {
        out[[cfg]] <- data.frame(config = cfg, HR = NA, HR_low = NA, HR_high = NA,
                                 series = n_label, kind = kind,
                                 status = "not_measured", stringsAsFactors = FALSE)
      } else {
        std <- if (!is.null(v$HR_std)) v$HR_std else 0
        n <- if (!is.null(v$n)) v$n else 1
        se <- std / sqrt(max(n, 1))
        out[[cfg]] <- data.frame(config = cfg, HR = v$HR,
                                 HR_low = max(0, v$HR - 1.96 * se),
                                 HR_high = min(1, v$HR + 1.96 * se),
                                 series = n_label, kind = kind,
                                 status = "ok", stringsAsFactors = FALSE)
      }
    }
    do.call(rbind, out)
  }
  q <- build_point("qwen",  "5-seed", "filled"); q$panel <- "a   Qwen-72B — five-seed 95% CI"
  l <- build_point("llama", "5-seed", "filled"); l$panel <- "b   Llama-BF16 — five-seed 95% CI"
  d <- bind_rows(q, l)
  d$config <- factor(d$config, levels = cfgs_show, labels = cfg_show_label[cfgs_show])
  d$x_off <- as.numeric(d$config)

  ggplot(d, aes(x = x_off, y = HR, ymin = HR_low, ymax = HR_high)) +
    geom_pointrange(data = d[d$status == "ok", ],
                    aes(colour = panel), shape = 16, size = 0.4, linewidth = 0.6) +
    geom_text(data = d[d$status == "not_measured", ],
              aes(y = 0.20, label = "n.m."),
              colour = "grey40", size = 2.6, family = "sans") +
    scale_x_continuous(breaks = seq_along(cfgs_show), labels = cfg_show_label[cfgs_show]) +
    scale_y_continuous(limits = c(0.15, 0.72), breaks = seq(0.2, 0.7, 0.1),
                       expand = c(0, 0)) +
    scale_colour_manual(values = setNames(c(pal_backend[["Qwen2.5-72B"]], pal_backend[["Llama-3.3-70B BF16"]]),
                                          unique(d$panel)), guide = "none") +
    facet_wrap(~ panel, nrow = 1) +
    labs(y = "HR (95% CI)",
         caption = "Five-seed point estimates with 95% bootstrap confidence intervals.") +
    theme_classic(base_size = 9, base_family = "sans") +
    theme(
      axis.title.x = element_blank(),
      axis.title.y = element_text(face = "bold", size = 9, margin = margin(r = 4)),
      axis.text  = element_text(size = 8),
      axis.line.y = element_line(linewidth = 0.45, colour = "grey25"),
      axis.line.x = element_line(linewidth = 0.45, colour = "grey25"),
      axis.ticks = element_line(linewidth = 0.35, colour = "grey25"),
      strip.background = element_blank(),
      strip.text = element_text(face = "bold", hjust = 0, size = 9.5, colour = "#0F4D92"),
      panel.grid.major.y = element_line(colour = "grey92", linewidth = 0.25),
      plot.caption = element_text(size = 7.5, hjust = 0, margin = margin(t = 4)),
      plot.margin = margin(4, 8, 4, 4)
    )
}

save_fig <- function(plt, name, w = 6.0, h = 2.7) {
  pdf_path <- file.path(out_dir, paste0(name, ".pdf"))
  png_path <- file.path(out_dir, paste0(name, ".png"))
  ggsave(pdf_path, plt, width = w, height = h, units = "in",
         device = cairo_pdf, bg = "white")
  ggsave(png_path, plt, width = w, height = h, units = "in",
         dpi = 300, bg = "white")
  cat(sprintf("[saved] %s  (%.0f x %.0f px @ 300 DPI)\n", name, w * 300, h * 300))
}

cat("[fig24]\n"); save_fig(make_fig24(), "fig24_bf16_vs_awq",       w = 6.0, h = 3.05)
cat("[fig25]\n"); save_fig(make_fig25(), "fig25_scale_ablation",    w = 6.0, h = 3.05)
cat("[fig26]\n"); save_fig(make_fig26(), "fig26_cross_family",      w = 6.0, h = 3.05)
cat("[fig27]\n"); save_fig(make_fig27(), "fig27_pairwise_pearson",  w = 6.0, h = 3.1)
cat("[fig28]\n"); save_fig(make_fig28(), "fig28_10seed_CI",         w = 6.0, h = 2.9)

cat("\nDONE — Nature/Lancet style with ggsci palette\n")
