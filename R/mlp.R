################################################################################
# MAST6100 Final Project: a two-hidden-layer neural network in base R
#
# The network is written out rather than called from a library so that every
# step can be inspected:
#
#   forward pass   z1 = X W1 + b1,  a1 = relu(z1)
#                  z2 = a1 W2 + b2, a2 = relu(z2)
#                  z3 = a2 W3 + b3, p  = sigmoid(z3)
#   loss           binary cross-entropy plus an L2 penalty on the weights
#   backward pass  the chain rule from the output back to the first layer
#   update         mini-batch stochastic gradient descent with momentum
#
# ReLU is max(0, z). Its derivative is 1 for z > 0 and 0 otherwise, which is why
# the backward pass multiplies by (z > 0). The sigmoid output makes p a
# probability, and the cross-entropy is the negative log likelihood of the
# Bernoulli model, so the network is a flexible extension of logistic regression.
################################################################################

# ---- helpers -----------------------------------------------------------------

.relu <- function(z) pmax(z, 0)
.sigmoid <- function(z) 1 / (1 + exp(-z))

# Standardise columns using training means and standard deviations. The same
# values are applied to validation and test rows, so nothing leaks.
.fit_scaler <- function(x) {
  mu <- colMeans(x)
  sd <- apply(x, 2, sd)
  sd[!is.finite(sd) | sd == 0] <- 1
  list(mu = mu, sd = sd)
}
.apply_scaler <- function(x, scaler) {
  sweep(sweep(x, 2, scaler$mu, "-"), 2, scaler$sd, "/")
}

# Forward pass, returning every intermediate value the backward pass needs.
# Biases are added with sweep(), not with matrix + vector: R recycles a vector
# over the whole matrix in column-major order, which is only the same as one
# bias per unit when the number of rows happens to equal the number of units.
.forward <- function(x, w) {
  z1 <- sweep(x %*% w$W1, 2, w$b1, "+")
  a1 <- .relu(z1)
  if (is.null(w$W2)) {
    z3 <- sweep(a1 %*% w$W3, 2, w$b3, "+")
    return(list(z1 = z1, a1 = a1, p = as.numeric(.sigmoid(z3))))
  }
  z2 <- sweep(a1 %*% w$W2, 2, w$b2, "+")
  a2 <- .relu(z2)
  z3 <- sweep(a2 %*% w$W3, 2, w$b3, "+")
  list(z1 = z1, a1 = a1, z2 = z2, a2 = a2, p = as.numeric(.sigmoid(z3)))
}

# Mean cross-entropy with the L2 penalty. Probabilities are clipped so that a
# confidently wrong prediction cannot produce an infinite loss.
.loss <- function(p, y, w, lambda) {
  p <- pmin(pmax(p, 1e-7), 1 - 1e-7)
  pen <- sum(w$W1^2) + sum(w$W3^2)
  if (!is.null(w$W2)) pen <- pen + sum(w$W2^2)
  -mean(y * log(p) + (1 - y) * log(1 - p)) + lambda / 2 * pen
}

# ---- fit ---------------------------------------------------------------------

fit_mlp <- function(x, y, x_val, y_val, hidden = c(32, 16), epochs = 200,
                    batch_size = 64, learning_rate = 0.005, momentum = 0.9,
                    lambda = 1e-4, patience = 8, min_epochs = 10, seed = 2026,
                    verbose = FALSE) {
  set.seed(seed)
  n <- nrow(x)
  p <- ncol(x)
  h1 <- hidden[1]
  h2 <- if (length(hidden) > 1) hidden[2] else NULL

  # He initialisation for ReLU layers: variance 2 / fan_in keeps the signal from
  # shrinking or exploding as it passes through the layers.
  w <- list(W1 = matrix(rnorm(p * h1, sd = sqrt(2 / p)), p, h1), b1 = rep(0, h1))
  if (!is.null(h2)) {
    w$W2 <- matrix(rnorm(h1 * h2, sd = sqrt(2 / h1)), h1, h2)
    w$b2 <- rep(0, h2)
  }
  last <- if (is.null(h2)) h1 else h2
  w$W3 <- matrix(rnorm(last, sd = sqrt(1 / last)), last, 1)
  w$b3 <- 0

  v <- lapply(w, function(m) m * 0)
  best <- list(loss = Inf, epoch = 0, w = w)
  history <- data.frame(epoch = integer(0), train_loss = numeric(0), val_loss = numeric(0))
  patience_left <- patience

  for (epoch in seq_len(epochs)) {
    order_idx <- sample(n)
    for (start in seq(1, n, by = batch_size)) {
      idx <- order_idx[start:min(start + batch_size - 1, n)]
      xb <- x[idx, , drop = FALSE]
      yb <- y[idx]
      f <- .forward(xb, w)
      nb <- length(idx)

      # dz3 is the derivative of the mean cross-entropy with respect to z3.
      dz3 <- matrix((f$p - yb) / nb, ncol = 1)

      if (is.null(h2)) {
        dW3 <- t(f$a1) %*% dz3
        db3 <- sum(dz3)
        da1 <- dz3 %*% t(w$W3)
        dz1 <- da1 * (f$z1 > 0)
        grads <- list(W1 = t(xb) %*% dz1 + lambda * w$W1, b1 = colSums(dz1),
                      W3 = dW3 + lambda * w$W3, b3 = db3)
      } else {
        dW3 <- t(f$a2) %*% dz3
        db3 <- sum(dz3)
        da2 <- dz3 %*% t(w$W3)
        dz2 <- da2 * (f$z2 > 0)
        da1 <- dz2 %*% t(w$W2)
        dz1 <- da1 * (f$z1 > 0)
        grads <- list(W1 = t(xb) %*% dz1 + lambda * w$W1, b1 = colSums(dz1),
                      W2 = t(f$a1) %*% dz2 + lambda * w$W2, b2 = colSums(dz2),
                      W3 = dW3 + lambda * w$W3, b3 = db3)
      }

      for (nm in names(w)) {
        v[[nm]] <- momentum * v[[nm]] - learning_rate * grads[[nm]]
        w[[nm]] <- w[[nm]] + v[[nm]]
      }
    }

    train_loss <- .loss(.forward(x, w)$p, y, w, lambda)
    val_loss <- .loss(.forward(x_val, w)$p, y_val, w, lambda)
    history <- rbind(history, data.frame(epoch = epoch, train_loss = train_loss,
                                         val_loss = val_loss))

    if (val_loss < best$loss - 1e-6) {
      best <- list(loss = val_loss, epoch = epoch, w = w)
      patience_left <- patience
    } else {
      patience_left <- patience_left - 1
      if (epoch >= min_epochs && patience_left <= 0) break
    }
    if (verbose && epoch %% 10 == 0) {
      cat(sprintf("    epoch %d  train %.4f  val %.4f\n", epoch, train_loss, val_loss))
    }
  }

  list(weights = best$w, best_epoch = best$epoch, best_val_loss = best$loss,
       history = history, hidden = hidden)
}

.predict_scaled <- function(weights, x) {
  as.numeric(.forward(x, weights)$p)
}

# ---- wrappers used by the cross-validation harness ---------------------------

# Build the design matrix, hold out a stratified 15% for early stopping, scale on
# the remaining 85%, and store the column order and scaler with the model.
fit_mlp_model <- function(d, predictors, hidden, seed, epochs = 200) {
  x <- model.matrix(reformulate(predictors), data = d)[, -1, drop = FALSE]
  y <- as.integer(d$churn == "Yes")

  keep <- stratified_split(d$churn, prop = 0.85, seed = seed)
  val_rows <- setdiff(seq_len(nrow(d)), keep)

  scaler <- .fit_scaler(x[keep, , drop = FALSE])
  m <- fit_mlp(.apply_scaler(x[keep, , drop = FALSE], scaler), y[keep],
               .apply_scaler(x[val_rows, , drop = FALSE], scaler), y[val_rows],
               hidden = hidden, epochs = epochs, seed = seed)
  m$scaler <- scaler
  m$columns <- colnames(x)
  m$predictors <- predictors
  m
}

predict_mlp_model <- function(m, newdata) {
  x <- model.matrix(reformulate(m$predictors), data = newdata)[, -1, drop = FALSE]
  # Align by name, so a fold that happens to miss a level cannot shift weights
  # onto the wrong column.
  x <- x[, m$columns, drop = FALSE]
  .predict_scaled(m$weights, .apply_scaler(x, m$scaler))
}
