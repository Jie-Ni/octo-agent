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

ARGS <- commandArgs(trailingOnly = TRUE)
metrics_path <- if (length(ARGS) >= 1) ARGS[1] else
  "C:/Users/Jie/Desktop/Octo_Agent_Project/1_REAL_paper/v7_artifacts/real_metrics_v2.json"
out_dir <- if (length(ARGS) >= 2) ARGS[2] else
  "C:/Users/Jie/Desktop/Octo_Agent_Project/1_REAL_paper/v7_artifacts/figs_v7_R"
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)

m <- fromJSON(metrics_path, simplifyVector = FALSE)
mt <- m$main_table

cfg_order <- c("B1","B2","B3","B4","octo_ca_only","octo_lv_only","octo_full")
cfg_label <- c("B1\nDirect","B2\nCoVe","B3\nHier.","B4\nDebate",
               "Octo\nCA only","Octo\nLV only","Octo\nFull")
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

# Nature / Lancet style theme — minimal, sans-serif, light bottom-only axis
theme_lancet_nature <- function(base_size = 9) {
  theme_classic(base_size = base_size, base_family = "sans") +
    theme(
      plot.title = element_text(face = "bold", size = base_size + 0.5,
                                hjust = 0, margin = margin(b = 4)),
      axis.title.x = element_blank(),
      axis.title.y = element_text(size = base_size, face = "bold",
                                  margin = margin(r = 4)),
      axis.text.x  = element_text(size = base_size - 1, lineheight = 0.85),
      axis.text.y  = element_text(size = base_size - 1),
      axis.line.y  = element_line(linewidth = 0.45, colour = "grey25"),
      axis.line.x  = element_line(linewidth = 0.45, colour = "grey25"),
      axis.ticks   = element_line(linewidth = 0.35, colour = "grey25"),
      axis.ticks.length = unit(2.5, "pt"),
      legend.position = c(0.01, 0.99),
      legend.justification = c(0, 1),
      legend.background = element_rect(fill = alpha("white", 0.9), colour = NA),
      legend.key.size = unit(0.30, "cm"),
      legend.text = element_text(size = base_size - 1.2),
      legend.title = element_blank(),
      legend.margin = margin(0, 0, 0, 0),
      panel.grid.major.y = element_line(colour = "grey92", linewidth = 0.25),
      panel.grid.minor.y = element_blank(),
      panel.grid.major.x = element_blank(),
      plot.margin = margin(4, 8, 4, 4)
    )
}

make_bar_pair <- function(d, fills, ylab, title_a, title_b) {
  d$config <- factor(d$config, levels = cfg_order, labels = cfg_label[cfg_order])
  d$backend <- factor(d$backend, levels = names(fills))
  d$value_plot <- ifelse(is.na(d$value) | d$status == "not_judged", 0, d$value)
  d$lbl <- ifelse(d$status == "not_judged", "",
                  ifelse(d$status == "low_n",
                         sprintf("%.2f*", d$value_plot),
                         sprintf("%.2f", d$value_plot)))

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
      geom_text(aes(label = lbl),
                position = position_dodge2(width = 0.85, preserve = "single"),
                vjust = -0.35, size = 2.3, family = "sans") +
      geom_text(data = sub[sub$status == "not_judged", ],
                aes(y = 0.10, label = "n.j."),
                position = position_dodge2(width = 0.85, preserve = "single"),
                size = 2.1, colour = "grey40", family = "sans") +
      scale_fill_manual(values = fills) +
      scale_y_continuous(limits = c(0, 1.18), breaks = seq(0, 1, 0.2),
                         expand = c(0, 0)) +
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
  fills <- c("AWQ-INT4" = lancet_cols[3],     # green
             "BF16 (full)" = lancet_cols[2])  # red
  pl <- make_bar_pair(d, fills, "HR / SR",
                      "a   HR — AWQ-INT4 vs BF16",
                      "b   SR — AWQ-INT4 vs BF16")
  pl$a + pl$b + plot_layout(ncol = 2)
}

# Fig 25 — Qwen-72B vs 14B
make_fig25 <- function() {
  q72 <- extract_be("qwen");     q72$backend <- "Qwen2.5-72B"
  q14 <- extract_be("qwen_14b"); q14$backend <- "Qwen2.5-14B"
  d <- bind_rows(
    q72 %>% pivot_longer(c(HR, SR), names_to = "metric", values_to = "value"),
    q14 %>% pivot_longer(c(HR, SR), names_to = "metric", values_to = "value")
  )
  fills <- c("Qwen2.5-72B" = lancet_cols[1],  # blue
             "Qwen2.5-14B" = lancet_cols[5])  # purple
  pl <- make_bar_pair(d, fills, "HR / SR",
                      "a   HR — Qwen2.5 scale ablation",
                      "b   SR — Qwen2.5 scale ablation")
  pl$a + pl$b + plot_layout(ncol = 2)
}

# Fig 26 — Cross-family
make_fig26 <- function() {
  q72 <- extract_be("qwen");        q72$backend <- "Qwen2.5-72B"
  bf  <- extract_be("llama");       bf$backend  <- "Llama-3.3-70B BF16"
  mi  <- extract_be("mistral_awq"); mi$backend  <- "Mistral-Large (B1-B3)"
  d <- bind_rows(
    q72 %>% pivot_longer(c(HR, SR), names_to = "metric", values_to = "value"),
    bf  %>% pivot_longer(c(HR, SR), names_to = "metric", values_to = "value"),
    mi  %>% pivot_longer(c(HR, SR), names_to = "metric", values_to = "value")
  )
  fills <- c("Qwen2.5-72B" = lancet_cols[1],            # blue
             "Llama-3.3-70B BF16" = lancet_cols[2],     # red
             "Mistral-Large (B1-B3)" = lancet_cols[3])  # green
  pl <- make_bar_pair(d, fills, "HR / SR",
                      "a   HR — three architectures",
                      "b   SR — three architectures")
  pl$a + pl$b + plot_layout(ncol = 2)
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

  # Lancet-NEJM friendly diverging: deep blue ← white → deep red
  pal <- c("#08306B","#2171B5","#6BAED6","#C6DBEF","#FFFFFF",
           "#FCBBA1","#FB6A4A","#CB181D","#67000D")

  ggplot(d, aes(col, row, fill = r)) +
    geom_tile(colour = "white", linewidth = 0.6) +
    geom_text(aes(label = sprintf("%.2f", r),
                  colour = abs(r) > 0.7),
              size = 3.0, family = "sans", show.legend = FALSE) +
    scale_colour_manual(values = c(`FALSE` = "grey20", `TRUE` = "white")) +
    scale_fill_gradientn(colours = pal, limits = c(0.0, 1.0),
                         name = expression(italic("r")),
                         breaks = seq(0, 1, 0.25),
                         oob = scales::squish) +
    facet_wrap(~ metric, nrow = 1) +
    coord_equal() +
    labs(caption = "Mistral-Large pairs use n=3 (B1-B3 overlap); others n=7.") +
    theme_classic(base_size = 9, base_family = "sans") +
    theme(
      axis.title = element_blank(),
      axis.text.x = element_text(angle = 30, hjust = 1, size = 8),
      axis.text.y = element_text(size = 8),
      axis.line   = element_blank(),
      axis.ticks  = element_blank(),
      strip.background = element_blank(),
      strip.text = element_text(face = "bold", hjust = 0, size = 9.5),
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
  q_master <- build_point("qwen", "5-seed master", "filled")
  q_ten    <- build_point("qwen", "10-seed combined", "open")
  l_master <- build_point("llama", "5-seed master", "filled")
  l_ten    <- build_point("llama", "10-seed combined", "open")

  q <- bind_rows(q_master, q_ten); q$panel <- "a   Qwen-72B — 5 vs 10 seeds (95% CI)"
  l <- bind_rows(l_master, l_ten); l$panel <- "b   Llama-BF16 — 5 vs 10 seeds (95% CI)"
  d <- bind_rows(q, l)
  d$config <- factor(d$config, levels = cfgs_show, labels = cfg_show_label[cfgs_show])
  d$series <- factor(d$series, levels = c("5-seed master","10-seed combined"))
  d$x_off <- as.numeric(d$config) + ifelse(d$series == "5-seed master", -0.18, 0.18)

  ggplot(d, aes(x = x_off, y = HR, ymin = HR_low, ymax = HR_high)) +
    geom_pointrange(data = d[d$status == "ok" & d$series == "5-seed master", ],
                    aes(colour = panel), shape = 16, size = 0.35, linewidth = 0.6) +
    geom_pointrange(data = d[d$status == "ok" & d$series == "10-seed combined", ],
                    aes(colour = panel), shape = 22, size = 0.45, fill = "white",
                    linewidth = 0.6) +
    geom_text(data = d[d$status == "not_measured", ],
              aes(y = 0.05, label = "n.m."),
              colour = "grey40", size = 2.6, family = "sans") +
    scale_x_continuous(breaks = seq_along(cfgs_show), labels = cfg_show_label[cfgs_show]) +
    scale_y_continuous(limits = c(0, 1.05), breaks = seq(0, 1, 0.2), expand = c(0, 0)) +
    scale_colour_manual(values = setNames(c(lancet_cols[1], lancet_cols[2]),
                                          unique(d$panel)), guide = "none") +
    facet_wrap(~ panel, nrow = 1) +
    labs(y = "HR (95% CI)",
         caption = "Filled circles: 5-seed master.  Open squares: 10-seed combined.  n.m. = not measured.") +
    theme_classic(base_size = 9, base_family = "sans") +
    theme(
      axis.title.x = element_blank(),
      axis.title.y = element_text(face = "bold", size = 9, margin = margin(r = 4)),
      axis.text  = element_text(size = 8),
      axis.line.y = element_line(linewidth = 0.45, colour = "grey25"),
      axis.line.x = element_line(linewidth = 0.45, colour = "grey25"),
      axis.ticks = element_line(linewidth = 0.35, colour = "grey25"),
      strip.background = element_blank(),
      strip.text = element_text(face = "bold", hjust = 0, size = 9.5),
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

cat("[fig24]\n"); save_fig(make_fig24(), "fig24_bf16_vs_awq",       w = 6.0, h = 2.7)
cat("[fig25]\n"); save_fig(make_fig25(), "fig25_scale_ablation",    w = 6.0, h = 2.7)
cat("[fig26]\n"); save_fig(make_fig26(), "fig26_cross_family",      w = 6.0, h = 2.7)
cat("[fig27]\n"); save_fig(make_fig27(), "fig27_pairwise_pearson",  w = 6.0, h = 3.1)
cat("[fig28]\n"); save_fig(make_fig28(), "fig28_10seed_CI",         w = 6.0, h = 2.9)

cat("\nDONE — Nature/Lancet style with ggsci palette\n")
