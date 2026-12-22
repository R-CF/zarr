#' Zarr package options
#'
#' Use this function to read or modify package options. On modifying an option,
#' if the new value is not valid then it is silently discarded and the original
#' setting remains.
#'
#' @param key Character. A key whose value to retrieve or modify. If missing,
#'   all options are returned. Option `use_cli` is a logical value that controls
#'   how objects are printed to the console. With the default of `TRUE`, and if
#'   package `cli` is installed, `cli` is used for formatted output. Set it to
#'   `FALSE` for plain text output, e.g. in documentation.
#' @param value Optional. The new value for the option.
#' @return Nothing if argument `value` is provided. The value of argument `key`
#'   if it is provided, or a `list` with all options otherwise.
#' @export
#' @examples
#' zarr_options()
zarr_options <- function(key, value) {
  if (missing(key))
    as.list(Zarr.options)
  else if (missing(value))
    Zarr.options[[key]]
  else {
    switch(key,
           'chunk_length'      = if (is.numeric(value) && value[1L] > 0) Zarr.options$chunk_length <- as.integer(value[1L]),
           'chunk_cache_bytes' = if (is.numeric(value) && value[1L] > 0) Zarr.options$chunk_cache_bytes <- as.numeric(value[1L]),
           'min_compress'      = if (is.numeric(value) && value[1L] > 0) Zarr.options$min_compress <- as.integer(value[1L]),
           'eps'               = if (is.numeric(value) && value[1L] > 0) Zarr.options$eps <- value[1L],
           'max_attributes'    = if (is.numeric(value) && value[1L] > 0) Zarr.options$max_attributes <- value[1L],
           'group_style'       = if (is.character(value)) Zarr.options$group_style <- value,
           'array_style'       = if (is.character(value)) Zarr.options$array_style <- value,
           'label_style'       = if (is.character(value)) Zarr.options$label_style <- value,
           'text_style'        = if (is.character(value)) Zarr.options$text_style <- value,
           'minor_style'       = if (is.character(value)) Zarr.options$minor_style <- value,
           'use_cli'           = if (is.logical(value) && !is.na(value[1L])) Zarr.options$use_cli <- value[1L]
    )
    .set_theme()
  }
}

# Set the theme for printing with cli, or NULL when cli is not to be used or is
# not available. An option that is not set, as in a file with options saved by
# an earlier version, is the same as TRUE.
.set_theme <- function() {
  assign('zarr_theme',
         if (!isFALSE(Zarr.options$use_cli) && requireNamespace('cli', quietly = TRUE)) .make_zarr_theme(),
         envir = Zarr.options)
}

# Internal function to make a Zarr theme for use with cli after any style has
# changed. Return a named list with ANSI styles that can be assigned to
# Zarr.options$zarr_theme
.make_zarr_theme <- function() {
  list('h1' = list('margin-top' = 0),
       'span.group' = list(fmt = do.call(cli::combine_ansi_styles, as.list(Zarr.options$group_style))),
       'span.array' = list(fmt = do.call(cli::combine_ansi_styles, as.list(Zarr.options$array_style))),
       'span.label' = list(fmt = do.call(cli::combine_ansi_styles, as.list(Zarr.options$label_style))),
       'span.text' = list(fmt = do.call(cli::combine_ansi_styles, as.list(Zarr.options$text_style))),
       'span.minor' = list(fmt = do.call(cli::combine_ansi_styles, as.list(Zarr.options$minor_style))))
}

#' Check if the name of a node is valid in Zarr
#'
#' @description
#' From the Zarr specification, the following constraints apply to node names:
#'
#' * must not be the empty string (""), except for the root node
#' * must not be a string composed only of period characters, e.g. "." or ".."
#' * must not start with the reserved prefix "__".
#'
#' Only punctuation characters in the set `-, _, .` are allowed. As an extension
#' to the Zarr specification, characters and numbers can be any UTF-8 code
#' point. When portability is an issue, restrict characters and numbers to the
#' set `A-Za-z0-9`.
#' @param name Character string with a node name to check.
#' @return `TRUE` if the node name is valid, `FALSE` otherwise.
#' @docType methods
#' @export
#' @examples
#' is_valid_node_name("simple_name")
#' is_valid_node_name("no spaces allowed!")
is_valid_node_name <- function(name) {
  nzchar(name) > 0L &&
  !grepl('^\\.*$', name) &&
  !grepl('^__', name) &&
  grepl("^[\\p{L}\\p{M}\\p{N}\\._-]+$", name, perl = TRUE)
}

# This function takes a path and turns it into a key by stripping the leading /
.path2key <- function(path) {
  substr(path, 2L, 10000L)
}

# This function takes a path and turns it into a prefix that points to the same
# object as the path.
.path2prefix <- function(path) {
  paste0(substr(path, 2L, 10000L), '/')
}

# This function takes a prefix and turns it into a key that points to the same
# object as the prefix.
.prefix2key <- function(prefix) {
  sub('/$', '', prefix)
}

# This function takes a prefix and turns it into a path that points to the same
# object as the prefix.
.prefix2path <- function(prefix) {
  paste0('/', sub('/$', '', prefix))
}

# Parse the metadata to a list. Argument txt is a JSON object, which is UTF-8
# encoded. JSON arrays are read as vectors where possible; a JSON array with a
# single element is marked with I() so that it is not confused with a single
# value, and is written as an array again.
# This function has some error correction code to correct for known problems but
# most malformed JSON objects will fail hard.
.parse_metadata <- function(txt) {
  parse <- function(txt) {
    .mark_singletons(jsonlite::fromJSON(txt, simplifyDataFrame = FALSE),
                     jsonlite::fromJSON(txt, simplifyVector = FALSE))
  }

  if (is.character(txt)) Encoding(txt) <- 'UTF-8'
  tryCatch(
    parse(txt),
    error = function(e) {
      if (grepl("lexical error", conditionMessage(e))) {
        txt |>
          gsub(pattern = ":\\s*-Inf", replacement = ': "-Infinity"', x = _) |>
          gsub(pattern = ":\\s*Inf",  replacement = ': "Infinity"',  x = _) |>
          gsub(pattern = ":\\s*NaN",  replacement = ': "NaN"',       x = _) |>
          parse()
      } else {
        stop(e) # nocov
      }
    }
  )
}

# Mark the JSON arrays with a single element in `simplified`, a parsed JSON
# document, with I(). `raw` is the same document parsed without simplification,
# in which every JSON array is an unnamed list.
.mark_singletons <- function(simplified, raw) {
  if (!is.list(raw)) return(simplified)
  if (is.null(names(raw)) && length(raw) == 1L && !is.list(raw[[1L]]) && !is.list(simplified))
    return(I(simplified))
  if (is.list(simplified) && length(simplified) == length(raw))
    for (i in seq_along(simplified))
      if (!is.null(simplified[[i]]))
        simplified[[i]] <- .mark_singletons(simplified[[i]], raw[[i]])
  simplified
}

.size_string <- function(size_in_bytes) {
  if (size_in_bytes < 1024) {
    return(paste(size_in_bytes, "Bytes"))
  } else if (size_in_bytes < 1048576) {
    return(paste(round(size_in_bytes / 1024, 2), "KB"))
  } else if (size_in_bytes < 1073741824) {
    return(paste(round(size_in_bytes / 1048576, 2), "MB"))
  } else {
    return(paste(round(size_in_bytes / 1073741824, 2), "GB"))
  }
}

#' Convert a list into a data.frame while shortening long strings. List elements
#' are pasted together.
#' @param list A `list` with data to print, usually metadata.
#' @param width Maximum width of character entries. If entries are longer than
#'   width - 3, they are truncated and then '...' added.
#' @return data.frame with slim columns
#' @noRd
.slim.data.frame <- function(list, width = 50L) {
  maxw <- width - 3L
  len <- length(list)
  if (len) {
    out <- vector('character', len)
    for (i in seq(len)) {
      c <- list[[i]]
      c <- paste(c, collapse = ", ")
      if (nchar(c) > width)
        c <- paste0(substring(c, 1, maxw), '...')
      out[i] <- c
    }
    out <- data.frame(name = names(list), value = out)
    out
  } else data.frame()
}

#' Test if vectors `x` and `y` have near-identical values.
#' @noRd
.near <- function(x, y) {
  abs(x - y) <= pmax(Zarr.options$eps * pmax(abs(x), abs(y)), 1e-12)
}

#' Determines the protocol to be used with a specified store location.
#' @noRd
# Extend the existing .protocol() to recognize S3 locations, both the
# s3:// URI scheme and virtual-hosted/path-style https:// URLs.
.protocol <- function(loc) {
  if (grepl('^s3://', loc, ignore.case = TRUE) ||
      grepl('^https?://[^/]*s3[.-]?[a-z0-9-]*\\.amazonaws\\.com', loc, ignore.case = TRUE, perl = TRUE))
    's3'
  else if (grepl('^http(s)?://', loc, ignore.case = TRUE))
    'http'
  else
    'local'
}

# Parse an S3 location string into bucket, prefix and region. Accepts
# s3://bucket/prefix, virtual-hosted-style https URLs (bucket in the
# hostname), and path-style https URLs (bucket as the first path segment).
# Region is NULL when it can't be determined from the URL (s3:// scheme,
# or a *.s3.amazonaws.com host, which is the us-east-1 legacy global
# endpoint) - paws.storage's default provider chain then resolves it from
# AWS_REGION / the shared config file.
# NOTE: virtual-hosted-style parsing assumes the bucket name contains no
# dots - a known AWS ambiguity, not specific to this function.
.parse_s3_location <- function(loc) {
  if (grepl('^s3://', loc, ignore.case = TRUE)) {
    rest <- sub('^s3://', '', loc, ignore.case = TRUE)
    parts <- strsplit(rest, '/', fixed = TRUE)[[1L]]
    return(list(bucket = parts[1L],
                prefix = if (length(parts) > 1L) paste(parts[-1L], collapse = '/') else '',
                region = NULL, endpoint = NULL))
  }

  m <- regmatches(loc, regexec('^(https?)://([^/]+)/?(.*)$', loc, perl = TRUE))[[1L]]
  if (length(m) != 4L)
    stop('Cannot parse S3 location: ', loc, call. = FALSE) # nocov
  scheme <- m[2L]; host <- m[3L]; path <- m[4L]

  if (grepl('^s3[.-]?[a-z0-9-]*\\.amazonaws\\.com$', host, ignore.case = TRUE, perl = TRUE)) {
    # AWS path-style: https://s3[.region].amazonaws.com/bucket/prefix
    parts <- strsplit(path, '/', fixed = TRUE)[[1L]]
    region <- sub('^s3[.-]?', '', sub('\\.amazonaws\\.com$', '', host, ignore.case = TRUE), ignore.case = TRUE)
    return(list(bucket = parts[1L],
                prefix = if (length(parts) > 1L) paste(parts[-1L], collapse = '/') else '',
                region = if (nzchar(region)) region else NULL, endpoint = NULL))
  }

  m2 <- regmatches(host, regexec('^(.+)\\.s3[.-]?([a-z0-9-]*)\\.amazonaws\\.com$', host, perl = TRUE))[[1L]]
  if (length(m2) == 3L)
    # AWS virtual-hosted: https://bucket.s3[.-region].amazonaws.com/prefix
    return(list(bucket = m2[2L], prefix = path,
                region = if (nzchar(m2[3L])) m2[3L] else NULL, endpoint = NULL))

  # Generic S3-compatible endpoint (MinIO, EMBASSY Cloud, Ceph RGW, ...):
  # path-style is the only convention that works reliably without knowing
  # the provider's virtual-hosted addressing rules, so assume it - bucket
  # is the first path segment, the endpoint is the scheme+host itself.
  parts <- strsplit(path, '/', fixed = TRUE)[[1L]]
  if (!length(parts) || !nzchar(parts[1L]))
    stop('Cannot determine bucket from S3 location: ', loc, call. = FALSE) # nocov
  list(bucket = parts[1L],
       prefix = if (length(parts) > 1L) paste(parts[-1L], collapse = '/') else '',
       region = NULL, endpoint = paste0(scheme, '://', host))
}

# Fetch URLs concurrently with curl's multi interface. Returns a list of raw
# vectors in the order of `urls`, NULL for a 404; any other status is an error.
.fetch_urls <- function(urls, host_con = 6L) {
  out  <- vector('list', length(urls))
  pool <- curl::new_pool(host_con = host_con)
  for (i in seq_along(urls)) local({
    i <- i
    curl::multi_add(curl::new_handle(url = urls[i]), pool = pool,
                    done = function(res) {
                      if (res$status_code == 200L) out[[i]] <<- res$content
                      else if (res$status_code != 404L)
                        stop('Error ', res$status_code, ' on ', urls[i], call. = FALSE)
                    },
                    fail = function(msg) stop(msg, ' on ', urls[i], call. = FALSE))
  })
  curl::multi_run(pool = pool)
  out
}

#' @rdname zarr-deprecated
#' @export
auto_chunk <- function(dims, max_chunk = Zarr.options$chunk_length) {
  .Deprecated("optimal_chunking", package = "zarr")
  nchunks <- ceiling(dims / max_chunk)
  as.integer(ceiling(dims / nchunks))
}

#' Register a Zarr domain for this session
#' @param domain An instance of a class descending from `zarr_domain`.
#' @param conventions Optional, a `list` with instances of classes descending
#'   from `zarr_convention` that the domain implements. These are registered
#'   with the domain name as owner, see [zarr_register_conventions()].
#' @return Nothing.
#' @export
zarr_register_domain <- function(domain, conventions = NULL) {
  if (inherits(domain, "zarr_domain")) {
    Zarr.domains[[domain$name]] <- domain
    if (!is.null(conventions))
      zarr_register_conventions(domain$name, conventions)
  }
}

#' Unregister a Zarr domain from this session
#' @description The domain is removed from the session, together with any
#'   conventions registered with the domain name as owner.
#' @param domain The name of the `zarr_domain` to unregister.
#' @return Nothing.
#' @export
zarr_unregister_domain <- function(domain) {
  if (is.character(domain)) {
    rm(list = domain, envir = Zarr.domains, inherits = FALSE)
    zarr_unregister_conventions(domain)
  }
}

#' List the Zarr domains registered in this session
#' @return A list with instances of `zarr_domain` descendant classes.
#' @export
zarr_domains <- function() {
  as.list(Zarr.domains)
}

# The identity of a convention: its UUID, or its schema URL if it has no UUID.
.convention_key <- function(cv) {
  if (nzchar(cv$uuid)) cv$uuid else cv$schema
}

#' Register Zarr conventions for this session
#'
#' @description Packages that implement Zarr conventions register them with
#'   this function, typically in their `.onLoad()` function, so that all
#'   conventions available in the session are listed by [zarr_conventions()].
#'   Domain packages can register their conventions together with the domain
#'   using the `conventions` argument of [zarr_register_domain()].
#' @details A convention is identified by its UUID, or by its schema URL if it
#'   has no UUID. A convention can only be registered by one owner. When an
#'   owner registers a convention that was already registered by another
#'   owner, a warning is given and the existing registration is kept. A
#'   convention that was already registered by the same owner is silently
#'   skipped.
#'
#'   An error is thrown when `owner` is not a single non-empty character
#'   string, or when `conventions` is not a `list` with instances of classes
#'   descending from `zarr_convention`.
#' @param owner Character string identifying the registering party, usually
#'   the package name, or the domain name when registering through
#'   [zarr_register_domain()].
#' @param conventions A `list` with instances of classes descending from
#'   `zarr_convention`.
#' @return Nothing.
#' @seealso [zarr_unregister_conventions()], [zarr_conventions()]
#' @export
zarr_register_conventions <- function(owner, conventions) {
  if (!is.character(owner) || length(owner) != 1L || !nzchar(owner))
    stop("Argument `owner` must be a character string", call. = FALSE)
  if (!is.list(conventions) || !all(vapply(conventions, inherits, logical(1L), "zarr_convention")))
    stop("Argument `conventions` must be a list of `zarr_convention` instances", call. = FALSE)

  reg <- Zarr.conventions$registry
  keys <- vapply(reg, function(e) .convention_key(e$convention), character(1L))
  for (cv in conventions) {
    i <- match(.convention_key(cv), keys)
    if (is.na(i)) {
      reg <- append(reg, list(list(owner = owner, convention = cv)))
      keys <- c(keys, .convention_key(cv))
    } else if (reg[[i]]$owner != owner)
      warning("Convention '", cv$name, "' is already registered by '", reg[[i]]$owner, "'", call. = FALSE)
  }
  Zarr.conventions$registry <- reg
  invisible(NULL)
}

#' Unregister Zarr conventions from this session
#'
#' @description All conventions registered by `owner` are removed from the
#'   session. Packages that register conventions should call this function in
#'   their `.onUnload()` function. Conventions registered through
#'   [zarr_register_domain()] are removed by [zarr_unregister_domain()].
#' @param owner Character string with the owner that registered the
#'   conventions.
#' @return Nothing.
#' @export
zarr_unregister_conventions <- function(owner) {
  if (is.character(owner) && length(owner) == 1L)
    Zarr.conventions$registry <- Filter(function(e) e$owner != owner, Zarr.conventions$registry)
  invisible(NULL)
}

#' List the Zarr conventions registered in this session
#'
#' @description This function lists the conventions registered in the
#'   session, by this package and by any other packages that have registered
#'   conventions with [zarr_register_conventions()] or
#'   [zarr_register_domain()].
#' @param details Logical flag to include the "spec", "description" and
#'   "owner" columns. Default is `FALSE`.
#' @return A `data.frame` with columns "name", "schema" and "uuid", and the
#'   "spec", "description" and "owner" columns if `details = TRUE`, with one
#'   row for each registered convention.
#' @export
#' @examples
#' zarr_conventions()
zarr_conventions <- function(details = FALSE) {
  reg <- Zarr.conventions$registry
  fld <- function(f) vapply(reg, function(e) e$convention[[f]], character(1L))
  out <- data.frame(name = fld("name"), schema = fld("schema"), uuid = fld("uuid"))
  if (isTRUE(details)) {
    out$spec <- fld("spec")
    out$description <- fld("description")
    out$owner <- vapply(reg, function(e) e$owner, character(1L))
  }
  out
}

#' Build a Zarr node
#'
#' This function polls the registered domains to see if they want to claim and
#' build the indicated node in the Zarr hierarchy. If no domain claims the node
#' a generic Zarr group or array is created.
#' @param name Character, the name of the node to be created.
#' @param metadata List, the metadata of the node to be created.
#' @param parent A `zarr_node`, the parent of the node to be created. `NULL` for
#'   the root node.
#' @return The newly created node, either from a domain or a generic
#'   `zarr_group` or `zarr_array`.
#' @noRd
.buildNode <- function(name, metadata, parent) {
  for (d in zarr_domains()) {
    node <- d$build(name, metadata, parent)
    if (inherits(node, 'zarr_node')) return(node)
  }

  # Fallback: return generic node
  if (metadata$node_type == 'group')
    zarr_group$new(name, metadata, parent, no_create_check = TRUE)
  else
    zarr_array$new(name, metadata, parent, no_create_check = TRUE)
}

# This internal function supports codec management for sharding
.build_codec_pipeline <- function(codec_configs, data_type, chunk_shape) {
  codecs <- list()
  for (cfg in codec_configs) {
    cdc <- switch(cfg$name,
      'transpose' = zarr_codec_transpose$new(length(chunk_shape), cfg$configuration),
      'bytes'     = zarr_codec_bytes$new(data_type, chunk_shape, cfg$configuration),
      'crc32c'    = zarr_codec_crc32c$new(),
      'blosc'     = zarr_codec_blosc$new(data_type = data_type, cfg$configuration),
      'zstd'      = zarr_codec_zstd$new(cfg$configuration),
      'gzip'      = zarr_codec_gzip$new(cfg$configuration),
      stop(paste('Unknown codec:', cfg$name), call. = FALSE)
    )
    codecs <- c(codecs, stats::setNames(list(cdc), cfg$name))
  }
  codecs
}

# Chunk element order. A Zarr chunk is serialised by its array->bytes codec in
# C order, after any array->array (transpose) codec has been applied. In R, the
# C-order serialisation of an array `y` is `as.vector(aperm(y, n:1))`, so the
# transpose codec and the serialisation together amount to a single
# permutation of an R-order chunk: `rev(order) + 1` with a transpose codec,
# `n:1` without one. These helpers apply that permutation once, instead of
# running the transpose codec and then permuting again for C order.

# The permutation from an R-order chunk of rank `n` to its serialised order,
# or `NULL` when the chunk is serialised in R order (the default transpose
# order `n-1, ..., 0` that this package writes).
.chunk_permutation <- function(codecs, n) {
  transp <- Filter(function(cdc) cdc$name == 'transpose', codecs)
  perm <- if (length(transp)) rev(transp[[1L]]$configuration$order) + 1L
          else rev(seq_len(n))
  if (identical(perm, seq_len(n))) NULL else perm
}

# Array extents and indices: integer when all values fit, double otherwise, like
# base::length(). Doubles hold whole numbers exactly up to 2^53.
.as_extent <- function(x) {
  if (any(x > .Machine$integer.max, na.rm = TRUE)) trunc(as.numeric(x)) else as.integer(x)
}

# Extents and indices as character, never in scientific notation.
.format_extent <- function(x) sprintf('%.0f', as.numeric(x))

# aperm() keeps the bits but drops the class of integer64 data
.aperm <- function(x, perm) {
  out <- aperm(x, perm)
  if (inherits(x, 'integer64')) class(out) <- 'integer64'
  out
}

# Encode an R-order chunk `x` to raw bytes.
.encode_chunk <- function(x, codecs, perm) {
  if (!is.null(perm)) x <- .aperm(x, perm)
  for (cdc in codecs)
    if (cdc$name != 'transpose') x <- cdc$encode(x)
  x
}

# Decode raw chunk bytes to an R-order array of `shape`.
.decode_chunk <- function(raw, codecs, perm, shape) {
  for (cdc in rev(codecs))
    if (cdc$name != 'transpose') raw <- cdc$decode(raw)
  if (is.null(perm)) {
    dim(raw) <- shape
    raw
  } else {
    dim(raw) <- shape[perm]
    .aperm(raw, order(perm))
  }
}
