################################################################################
# MAST6100 Final Project: gradient check for the hand-written network
#
# A central finite difference of the loss is compared with the analytic
# gradient for every weight matrix and bias vector, in a one-layer and a
# two-layer network. This is the check quoted in the report; it runs in under a
# second and is part of run_all.R.
################################################################################

source("R/00_setup.R")
source("R/mlp.R")

set.seed(2026)
n <- 16
p <- 4
X <- matrix(rnorm(n * p), n, p)
y <- rbinom(n, 1, 0.5)

make_weights <- function(hidden) {
  h1 <- hidden[1]
  w <- list(W1 = matrix(rnorm(p * h1, sd = 0.4), p, h1), b1 = rnorm(h1, sd = 0.1))
  if (length(hidden) > 1) {
    h2 <- hidden[2]
    w$W2 <- matrix(rnorm(h1 * h2, sd = 0.4), h1, h2)
    w$b2 <- rnorm(h2, sd = 0.1)
    last <- h2
  } else {
    last <- h1
  }
  w$W3 <- matrix(rnorm(last, sd = 0.4), last, 1)
  w$b3 <- rnorm(1, sd = 0.1)
  w
}

analytic_grads <- function(w, lambda) {
  f <- .forward(X, w)
  dz3 <- matrix((f$p - y) / n, ncol = 1)
  if (is.null(w$W2)) {
    dW3 <- t(f$a1) %*% dz3
    db3 <- sum(dz3)
    da1 <- dz3 %*% t(w$W3)
    dz1 <- da1 * (f$z1 > 0)
    list(W1 = t(X) %*% dz1 + lambda * w$W1, b1 = colSums(dz1),
         W3 = dW3 + lambda * w$W3, b3 = db3)
  } else {
    dW3 <- t(f$a2) %*% dz3
    db3 <- sum(dz3)
    da2 <- dz3 %*% t(w$W3)
    dz2 <- da2 * (f$z2 > 0)
    da1 <- dz2 %*% t(w$W2)
    dz1 <- da1 * (f$z1 > 0)
    list(W1 = t(X) %*% dz1 + lambda * w$W1, b1 = colSums(dz1),
         W2 = t(f$a1) %*% dz2 + lambda * w$W2, b2 = colSums(dz2),
         W3 = dW3 + lambda * w$W3, b3 = db3)
  }
}

max_relative_error <- function(hidden, lambda = 1e-3) {
  set.seed(99)
  w <- make_weights(hidden)
  g <- analytic_grads(w, lambda)
  loss <- function(par) .loss(.forward(X, par)$p, y, par, lambda)
  eps <- 1e-6
  worst <- 0
  for (nm in names(w)) {
    for (k in seq_along(w[[nm]])) {
      wp <- w; wp[[nm]][k] <- wp[[nm]][k] + eps
      wm <- w; wm[[nm]][k] <- wm[[nm]][k] - eps
      numeric_grad <- (loss(wp) - loss(wm)) / (2 * eps)
      analytic <- as.numeric(g[[nm]])[k]
      rel <- abs(numeric_grad - analytic) / max(1e-8, abs(numeric_grad))
      worst <- max(worst, rel)
    }
  }
  worst
}

cat("Gradient check: central finite difference against backpropagation\n")
results <- data.frame(
  architecture = c("one hidden layer (5 units)", "two hidden layers (4 and 2 units)"),
  parameters = c(length(unlist(make_weights(5))), length(unlist(make_weights(c(4, 2))))),
  max_relative_error = c(max_relative_error(5), max_relative_error(c(4, 2)))
)
print_table(results, digits = 10)
stopifnot(all(results$max_relative_error < 1e-5))
cat("Every weight and bias agrees to better than 1e-5 relative error.\n")
