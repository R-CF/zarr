#' Zarr Array
#'
#' @description This class implements a Zarr array. A Zarr array is stored in a
#'   node in the hierarchy of a Zarr data set. The array contains the data for
#'   an object.
#' @docType class
#' @export
zarr_array <- R6::R6Class('zarr_array',
  inherit = zarr_node,
  cloneable = FALSE,
  private = list(
    # The data type of the array, a zarr_data_type instance
    .data_type = NULL,

    # An instance of `chunk_grid_regular` to manage data chunking and I/O.
    .chunking = NULL,

    # Should cells with `fill_value` be converted to `NA` or be presented "raw"?
    .raw_read = FALSE,

    # Returns a list with pre, sep and scalar elements that describe the
    # chunk key encoding of the array.
    chunk_key_encoding = function() {
      if (private$.metadata$zarr_format == 2L) {
        list(pre = '',
             sep = private$.metadata$dimension_separator %||% '.',
             scalar = '0')
      } else {
        if (private$.metadata$chunk_key_encoding$name == 'default')
          list(pre = paste0('c', private$.metadata$chunk_key_encoding$configuration$separator),
               sep = private$.metadata$chunk_key_encoding$configuration$separator %||% '/',
               scalar = 'c')
        else # v2 chunking
          list(pre = '',
               sep = private$.metadata$chunk_key_encoding$configuration$separator %||% '.',
               scalar = '0')
      }
    }
  ),
  public = list(
    #' @description Initialize a new array in a Zarr hierarchy. The array will
    #'   be created in the store if it does not yet exist, opened otherwise.
    #' @param name The name of the array. Ignored for a single-array store.
    #' @param metadata List with the metadata of the array, or an instance of
    #'   class [array_builder].
    #' @param parent The parent [zarr_group] instance of this new array, or the
    #'   [zarr] object for a single-array store.
    #' @param no_create_check Optional, logical flag to indicate if a check for
    #'   existence of the group in the store should be made. Default is `FALSE`.
    #'   Set to `TRUE` only when existence has been established before calling
    #'   this method.
    #' @return An instance of `zarr_array`.
    initialize = function(name, metadata, parent, no_create_check = FALSE) {
      if (inherits(metadata, 'array_builder')) {
        ab <- metadata
        metadata <- ab$metadata()
      } else ab <- array_builder$new(metadata)
      if (!ab$is_valid())
        stop('Invalid metadata for an array', call. = FALSE) # nocov

      if (!no_create_check) {
        # Create the array in the store if it does not yet exist
        if (inherits(parent, 'zarr')) {
          # Single-array store so array goes in the store root
          if (is.null(parent$store$get_metadata(.path2prefix(parent$path))))
            metadata <- parent$store$create_array(name = '', metadata = metadata)
        } else if (is.null(parent$store$get_metadata(paste0(parent$prefix, name, '/')))) {
          metadata <- parent$store$create_array(parent = parent$path, name = name, metadata = metadata)
        }
      }

      super$initialize(name, metadata, parent)
      private$.glyph <- '\u2317'

      private$.data_type <- ab$data_type
      private$.chunking <- ab$chunk_shape
      private$.chunking$data_type <- private$.data_type
      private$.chunking$store <- private$.store
      private$.chunking$array_prefix <- self$prefix
      private$.chunking$codecs <- ab$codecs
      private$.chunking$chunk_encoding <- private$chunk_key_encoding()

      if (inherits(parent, 'zarr_group')) parent$set_node(self)
      else parent$root <- self
    },

    #' @description Print a summary of the array to the console.
    #' @param ... Arguments passed on to the `print_attributes()` method, such as
    #'   `max_attributes` and `root`.
    print = function(...) {
      meta <- private$.metadata
      shp <- .format_extent(meta$shape)
      dim_names <- meta$dimension_names %||% meta$attributes$`_ARRAY_DIMENSIONS`

      if (is.list(Zarr.options$zarr_theme)) {
        this_div <- cli::cli_div(theme = Zarr.options$zarr_theme)
        cli::cli_h1('Zarr array {.strong {private$.glyph}} {.strong {private$.name}}')
        cli::cli_alert_info('{.label Path      :} {.text {self$path}}')
        if (nzchar(private$.domain))
          cli::cli_alert_info('{.label Domain    :} {.text {private$.domain}}')
        cli::cli_alert_info('{.label Data type :} {.text {private$.data_type$data_type}}')
        if (len <- length(shp)) {
          shp <- paste(shp, collapse = ', ')
          if (!is.null(dim_names))
            shp <- paste0(shp, ' [', paste(dim_names[1:len], collapse = ', '), ']')
          cli::cli_alert_info('{.label Shape     :} {.text {shp}}')
          cli::cli_alert_info('{.label Chunk grid:} {.text {paste(private$.chunking$grid, collapse = ", ")}} {.minor [{paste(private$.chunking$chunk_shape, collapse = " x ")}]}')
        } else {
          cli::cli_alert_info('{.label Shape     :} {.text (scalar)}')
          cli::cli_alert_info('{.label Chunk grid:} {.text (scalar)}')
        }
        cli::cli_end(this_div)
      } else {
        cat('<Zarr array>', private$.glyph, private$.name, '\n')
        cat('Path      :', self$path, '\n')
        if (nzchar(private$.domain))
          cat('Domain    :', private$.domain, '\n')
        cat('Data type :', private$.data_type$data_type, '\n')
        if (length(shp)) {
          cat('Shape     :', shp)
          if (is.null(dim_names)) cat('\n')
          else cat(' [', paste(dim_names[1:length(shp)], collapse = ', '), ']\n', sep = '')
          cat('Chunking  :', meta$chunk_grid$configuration$chunk_shape, '\n')
        } else {
          cat('Shape     : (scalar)\n')
          cat('Chunking  : (scalar)\n')
        }
      }
      private$print_details()
      self$print_attributes(...)
      invisible(self)
    },

    #' @description Produce a named character vector with a summary of the array
    #'   including its name, data type, shape (with dimension names if
    #'   available) and the chunking.
    #' @return Named character vector with details of the array.
    details = function() {
      nm <- private$.name
      if (!nzchar(nm))
        nm <- '(root array)'
      shp <- .format_extent(private$.metadata$shape)
      shp <- if (length(shp)) {
        dim_names <- private$.metadata$dimension_names %||% private$.metadata$attributes$`_ARRAY_DIMENSIONS`
        if (is.null(dim_names)) paste(shp, collapse = ', ')
        else  paste(mapply(function(dn, shp) paste(dn, shp, sep = ' = '), dim_names, shp), collapse = ', ')
      } else '(scalar)'
      c(name = nm, data_type = private$.data_type$data_type, shape = shp)
    },

    #' @description Prints this array to a hierarchy. Usually called from the
    #'   Zarr object or a group to display the full group hierarchy.
    #' @param idx,total Arguments to control indentation. Ignored if package
    #'   `cli` is installed.
    hierarchy_nodes = function(idx, total) {
      details <- self$details()
      if (is.list(Zarr.options$zarr_theme)) {
        this_div <- cli::cli_div(theme = append(Zarr.options$zarr_theme,
                                                list('ul.array' = list('list-style-type' = private$.glyph))))
        this_grp <- cli::cli_ul(class = 'array')
        cli::cli_li('{.array {details["name"]}} {.minor [{details["data_type"]}] [{details["shape"]}]}')
        cli::cli_end(this_grp)
        cli::cli_end(this_div)
      } else {
        if (!nzchar(private$.name))
          paste(private$.glyph, details["name"], details["shape"], '\n')
        else {
          knot <- if (idx == total) '\u2514 ' else '\u251C '
          paste0(knot, private$.glyph, ' ', details["name"], ' [', details["shape"], ']\n')
        }
      }
    },

    #' @description Read some or all of the array data for the array. For all
    #'   types other than logical, any data elements with the `fill_value` of
    #'   the Zarr data type are set to `NA` unless the `raw_read` field is
    #'   `TRUE`. Consequently, a value that was legitimately written and that is
    #'   equal to the `fill_value` is also read as `NA`.
    #' @param selection A list as long as the array has dimensions where each
    #'   element is a range of indices along the dimension to read. If missing
    #'   or `NULL`, the entire array will be read.
    #' @details An error is thrown when more than `.Machine$integer.max` elements
    #'   are selected along any dimension of an array with two or more
    #'   dimensions, as R cannot represent the result. Arrays with a single
    #'   dimension do not have this restriction.
    #' @return A vector, matrix or array of data.
    read = function(selection) {
      array_shape <- private$.metadata$shape
      if (missing(selection) || is.null(selection))
        selection <- lapply(array_shape, function(d) c(1L, d))
      if (length(selection) == length(array_shape)) {
        start <- sapply(selection, min)
        stop  <- sapply(selection, max)
        if (any(start < 1L | start > array_shape | stop > array_shape))
          stop('Array selection indices are out of bounds', call. = FALSE) # nocov
        if (length(start) > 1L && any(stop - start >= .Machine$integer.max))
          stop('Cannot read more than ', .Machine$integer.max, ' elements along a ',
               'dimension of a matrix or array; select a smaller range', call. = FALSE)
        data <- private$.chunking$read(start, stop)

        fill <- private$.data_type$fill_value
        if (!private$.raw_read && !(is.na(fill) && !is.nan(fill))) { # NA: no fill value
          Rtype <- private$.data_type$Rtype
          if (is.nan(fill))
            data[which(is.nan(data))] <- NA
          else if (Rtype %in% c('integer', 'integer64'))
            data[data == fill] <- NA
          else if (!(Rtype %in% c('logical', 'character')))
            data[.near(data, fill)] <- NA
        }
      } else
        stop('`selection` list must have the same length as the shape of the array', call. = FALSE) # nocov

      data
    },

    #' @description Write data for the array. The data will be chunked, encoded
    #'   and persisted in the store that the array is using. Prior to writing,
    #'   any `NA` values are assigned the `fill_value` of the array. Note that
    #'   the logical type cannot encode `NA` in Zarr and any `NA` values are set
    #'   to `FALSE`.
    #' @param data An R vector, matrix or array with the data to write. The data
    #'   in the R object has to agree with the data type and rank of the array.
    #' @param selection Optional. A `list` as long as the array has dimensions
    #'   where each element is a range of indices along the dimension to write.
    #'   If missing, the `data` object must have the same size as the array.
    #'   Ignored when the array is scalar.
    #' @param flush Logical, default is `TRUE`. Should the chunks that have been
    #'   written to be flushed to the store (`TRUE`), or should they be left
    #'   stale for further writes to the same chunk (`FALSE`). Leaving the
    #'   chunks stale for further writing leads to better performance when
    #'   chunks are written to multiple times. Call the `flush()` method to
    #'   persist data in stale chunks.
    #' @details An error is thrown when the selection extends beyond the
    #'   shape of the array, including when `selection` is missing and
    #'   `data` is larger than the array. Use `resize()` first to grow the
    #'   array.
    #' @return Self, invisibly.
    write = function(data, selection, flush = TRUE) {
      if (private$.store$read_only)
        stop('Cannot write to a read-only Zarr store', call. = FALSE)
      Rtype <- private$.data_type$Rtype
      if (if (Rtype == 'integer64') !bit64::is.integer64(data) else storage.mode(data) != Rtype)
        stop('Data is of a different type than the array', call. = FALSE) # nocov

      ddim <- dim(data) %||% length(data)
      ndata <- length(ddim)

      array_shape <- private$.metadata$shape
      if (!length(array_shape)) { # Scalar array
        if (ndata == 1L && ddim == 1L) {
          private$.chunking$write(data)
          return(invisible(self))
        } else
          stop('Writing to a scalar array can include only a single value as `data`', call. = FALSE) # nocov
      }

      if (missing(selection))
        selection <- lapply(ddim, function(d) c(1L, d))
      nsel <- length(selection)
      if (nsel != length(array_shape))
        stop('`selection` list must have the same length as the shape of the array', call. = FALSE) # nocov
      start <- sapply(selection, min)
      stop  <- sapply(selection, max)
      if (any(start < 1L | stop > array_shape))
        stop('Array selection indices are out of bounds', call. = FALSE)
      sdim  <- stop - start + 1L

      if (nsel < ndata)
        stop("Data has higher rank than the selection indices", call. = FALSE) # nocov
      if (!(nsel == ndata && all(ddim == sdim))) {
        # Broadcast `data` to selection dimensions
        ddim <- c(rep(1L, nsel - ndata), ddim)
        if (any(!(ddim == sdim | ddim == 1L)))
          stop("Cannot broadcast data to selection dimensions", call. = FALSE) # nocov
        data <- array(data, dim = ddim)
        if ((proddim <- prod(sdim)) != prod(ddim))
          data <- array(rep(data, each = proddim), dim = sdim)
      }
      dt <- private$.data_type
      data[is.na(data)] <- dt$fill_value
      private$.chunking$write(data, start, stop, flush)

      invisible(self)
    },

    #' @description Persist the data in all chunks with pending edits to the
    #'   store.
    flush = function() {
      private$.chunking$flush()
    },

    #' @description Copy this array to another store. The chunks of this array
    #'   are copied as stored and without decoding, so the copy is
    #'   byte-identical. For a sharded array, whole shards are copied.
    #' @details This is a method for internal use. It is called by the
    #'   [zarr_group] `copy_to()` method, which itself is called by the [zarr]
    #'   `save_to()` method.
    #'
    #'   An error is raised if this array uses storage transformers.
    #' @param dest The `zarr` or `zarr_group` instance to copy this array into.
    #' @param verbose A `list` with details for providing feedback; empty if no
    #'   feedback is requested.
    #' @return The object in argument `dest` with this array copied into it.
    copy_to = function(dest, verbose) {
      # Create an identical array in dest
      arr <- zarr_array$new(private$.name, private$.metadata, dest)

      # Set up the environment
      src <- private$.chunking
      dst <- arr$chunking
      src$flush()
      keys  <- src$chunk_keys()
      skeys <- paste0(self$prefix, keys)

      # Feedback
      pb <- FALSE
      if (!is.null(verbose)) {
        verbose$arrays_done <- verbose$arrays_done + 1L
        if (is.list(Zarr.options$zarr_theme)) {
          this_div <- cli::cli_div(theme = Zarr.options$zarr_theme)

          if (length(keys) > 2L) {
            pb <- TRUE
            cli::cli_progress_bar(format = '{.label Array} {.array {self$name}} {.label | {pb_bar} | {pb_percent}}', total = length(keys))
          }
        } else
          cat(sprintf('Copying array "%s" (%d/%d)\n', self$name, verbose$arrays_done, verbose$arrays))
      }

      # Copy the raw chunks over to the new array
      for (b in split(seq_along(keys), ceiling(seq_along(keys) / 100L))) {
        bufs <- private$.store$get_many(skeys[b])
        for (i in seq_along(b)) {
          if (!is.null(bufs[[i]])) dst$write_raw(keys[b[i]], bufs[[i]])
          if (pb) cli::cli_progress_update()
        }
      }
      if (!is.null(verbose) && is.list(Zarr.options$zarr_theme)) {
        cli::cli_alert_success('{.label Created array} {.array {private$.glyph} {self$name}} {.minor ({verbose$arrays_done}/{verbose$arrays})}')
        cli::cli_end(this_div)
      }

      dest
    },

    #' @description Resize the array, growing or shrinking any combination of
    #'   dimensions at either end in one pass. Existing chunk payload is never
    #'   rewritten, except for a chunk left straddling a shrinking, non-chunk-
    #'   aligned high-end boundary (its excess elements become `NA`).
    #'
    #'   Because the chunk grid is fixed, `low` can only move in whole chunks:
    #'   values are rounded outward to the nearest chunk (more space added
    #'   when growing, less removed when shrinking), so the array's origin
    #'   may land ahead of where the actual data starts; those cells read as
    #'   `NA`. `high` is not constrained this way.
    #' @param low,high Integer vectors, one element per array dimension.
    #'   Positive grows that end, negative shrinks it, `0` (default) leaves
    #'   it unchanged.
    #' @return Self, invisibly.
    resize = function(low, high) {
      if (private$.store$read_only)
        stop('Cannot write to a read-only Zarr store', call. = FALSE)
      shape <- private$.metadata$shape
      nd <- length(shape)
      if (!nd) stop('Cannot resize a scalar array; see `promote()`', call. = FALSE) # nocov
      if (missing(low))  low  <- integer(nd)
      if (missing(high)) high <- integer(nd)
      if (length(low) != nd || length(high) != nd)
        stop('`low` and `high` must have one element per dimension of the array', call. = FALSE)

      private$.chunking$resize(low, high)
      private$.metadata$shape <- private$.chunking$array_shape
      private$.meta_dirty <- TRUE
      self$save()
      invisible(self)
    },

    #' @description Insert a new dimension into the array, increasing its
    #'   rank by one. This operation doesn't
    #'   grow an existing dimension, it creates one where there wasn't one before
    #'   — the typical case being promoting a 0-d scalar array to rank 1, or
    #'   giving an existing array a new leading dimension (e.g. turning a
    #'   `(lat, lon)` array into a `(time, lat, lon)` array once a second
    #'   file/time step becomes available).
    #'
    #'   Existing chunk payload is moved, never re-encoded: inserting a
    #'   size-`length` dimension whose chunk size equals `length` never changes
    #'   the relative order of elements in the encoded byte stream, for any
    #'   array rank or transpose order, because a size-1-chunk dimension never
    #'   contributes more than a single (vacuous) index to the enumeration.
    #'   So every existing chunk is just renamed with a "0" grid index
    #'   inserted at `dimension`. The new dimension therefore always starts out as
    #'   exactly one full chunk; grow it afterwards with `resize()`.
    #' @param dimension Integer. 1-based position of the new dimension in the
    #'   resulting shape; `1` prepends it, `rank + 1` appends it.
    #' @param length The size of the new dimension, and also its chunk size.
    #'   Default `1L`.
    #' @return Self, invisibly.
    promote = function(dimension, length = 1L) {
      if (private$.store$read_only)
        stop('Cannot write to a read-only Zarr store', call. = FALSE)
      if (inherits(private$.chunking, 'chunk_grid_sharded'))
        stop('`promote()` is not supported for sharded arrays', call. = FALSE)

      old_shape <- private$.metadata$shape
      old_chunk <- private$.chunking$chunk_shape
      r <- length(old_shape)
      if (dimension < 1L || dimension > r + 1L)
        stop('`dimension` must be between 1 and ', r + 1L, ' for an array of rank ', r, call. = FALSE)
      if (length < 1L)
        stop('`length` must be a positive integer', call. = FALSE) # nocov

      if (r == 0L) {
        new_shape <- as.integer(length)
        new_chunk <- as.integer(length)
      } else {
        new_shape <- append(old_shape, as.integer(length), after = dimension - 1L)
        new_chunk <- append(as.integer(old_chunk), as.integer(length), after = dimension - 1L)
      }

      ab <- array_builder$new()
      ab$data_type   <- private$.data_type$data_type
      ab$fill_value  <- private$.data_type$fill_value
      ab$shape       <- new_shape
      ab$chunk_shape <- new_chunk
      for (cdc in private$.chunking$codecs) {
        if (!(cdc$name %in% c('transpose', 'bytes', 'vlen-utf8', 'ucs-4'))) {
          frag <- cdc$metadata_fragment()
          ab$add_codec(frag$name, frag$configuration)
        }
      }

      new_meta <- ab$metadata()
      if (length(private$.metadata$attributes))
        new_meta$attributes <- private$.metadata$attributes
      # Note: any existing `dimension_names` is deliberately dropped here —
      # its length no longer matches the new rank. Set a fresh one via
      # set_attribute()/the dedicated field once the new axis has a name.

      cke <- private$chunk_key_encoding()
      private$.chunking$insert_dimension(dimension)
      private$.store$set_metadata(self$prefix, new_meta)

      # Rebuild live objects from the persisted metadata, exactly as
      # zarr_array$initialize() does for a freshly opened array. Necessary
      # because array_builder's chunk_shape<- setter doesn't refresh any
      # codec already built against the transient auto-chunk shape from
      # when shape<- ran above.
      ab2 <- array_builder$new(new_meta)
      private$.metadata  <- new_meta
      private$.data_type <- ab2$data_type
      private$.chunking  <- ab2$chunk_shape
      private$.chunking$data_type      <- private$.data_type
      private$.chunking$store          <- private$.store
      private$.chunking$array_prefix   <- self$prefix
      private$.chunking$codecs         <- ab2$codecs
      private$.chunking$chunk_encoding <- cke

      invisible(self)
    }
  ),
  active = list(
    #' @field data_type (read-only) Retrieve the data type of the array.
    data_type = function(value) {
      if (missing(value))
        private$.data_type
    },

    #' @field shape (read-only) Retrieve the shape of the array, an integer
    #'   vector, or a double vector if any extent exceeds
    #'   `.Machine$integer.max`.
    shape = function(value) {
      if (missing(value))
        private$.metadata$shape
    },

    #' @field chunking (read-only) The chunking engine for this array.
    chunking = function(value) {
      if (missing(value))
        private$.chunking
    },

    #' @field chunk_separator (read-only) Retrieve the separator to be used for
    #' creating store keys for chunks.
    chunk_separator = function(value) {
      if (missing(value))
        private$.metadata$chunk_key_encoding$configuration$separator
    },

    #' @field codecs The list of codecs that this array uses for encoding data
    #' (and decoding in inverse order).
    codecs = function(value) {
      if (missing(value))
        private$.chunking$codecs
    },

    #' @field raw_read Set or retrieve the logical flag that indicates if data
    #'   read from a Zarr store should have cells with the `fill_value` of the
    #'   array be converted to `NA` (`FALSE`) or kept as-is (`TRUE`). The value
    #'   applies to the array for all subsequent reads.
    raw_read = function(value) {
      if (missing(value)) private$.raw_read
      else if (is.logical(value) && length(value) == 1L) private$.raw_read <- value
      else stop('The raw_read property must be set with a single logical value', call. = FALSE) # nocov
    }
  )
)

# --- S3 functions ---
#' Compact display of a Zarr array
#' @param object A `zarr_array` instance.
#' @param ... Ignored.
#' @export
#' @examples
#' fn <- system.file("extdata", "africa.zarr", package = "zarr")
#' africa <- open_zarr(fn)
#' tas <- africa[["/tas"]]
#' str(tas)
str.zarr_array <- function(object, ...) {
  cat('Zarr array: [', object$data_type$data_type, '] shape [',
      paste(.format_extent(object$shape), collapse = ', '), '] chunk [',
      paste(object$chunking$chunk_shape, collapse = ', '), ']', sep = '')
}

#' Extract or replace parts of a Zarr array
#'
#' These operators can be used to extract or replace data from an array by
#' indices. Normal R array selection rules apply. The only limitation is that
#' the indices have to be consecutive.
#'
#' @param x A `zarr_array` object of which to extract or replace the data.
#' @param i,j,... Indices specifying elements to extract or replace. Indices are
#'   numeric, empty (missing) or `NULL`. Fractional values are truncated.
#'   The number of indices has to agree with the dimensionality of the array.
#' @param drop If `TRUE` (the default), degenerate dimensions are dropped, if
#'   `FALSE` they are retained in the result.
#' @return When extracting data, a vector, matrix or array, having dimensions as
#'   specified in the indices. When replacing data, returns `x` invisibly.
#' @rdname array-indexing
#' @export
#' @docType methods
#' @examples
#' x <- array(1:100, c(10, 10))
#' z <- as_zarr(x)
#' arr <- z[["/"]]
#' arr[3:5, 7:9]
"[.zarr_array" <- function(x, i, j, ..., drop = TRUE) {
  caller_env <- parent.frame()

  sc <- sys.call()
  args <- sc[-(1:2)]      # remove function name and x
  args$drop <- NULL       # remove drop if present

  selection <- if (length(args) == 1L && identical(args[[1L]], quote(expr = ))) NULL
               else .index_selection(x, args, caller_env)
  data <- x$read(selection)
  if (drop) drop(data) else data
}

#' @rdname array-indexing
#' @param value The value to assign to the Zarr array. This must have the same
#'   shape as the slab being implied by the indices, with standard R recycling
#'   rules applying.
#' @export
#' @examples
#' arr[3, 7:9] <- 1L
#' arr[3:5, 7:9]
#'
`[<-.zarr_array` <- function(x, ..., value) {
  selection <- .index_selection(x, match.call(expand.dots = FALSE)$..., parent.frame())
  sdim <- vapply(selection, function(s) s[2L] - s[1L] + 1, numeric(1L))
  if (length(sdim) > 1L && is.null(dim(value)) && length(value) == prod(sdim))
    dim(value) <- sdim
  x$write(value, selection)
  invisible(x)
}

# Convert unevaluated `[` / `[<-` index arguments into a list of index ranges
# for `zarr_array$read()` and `$write()`. Empty indices select the full extent.
.index_selection <- function(x, args, env) {
  nd <- length(x$shape)
  if (length(args) != nd)
    stop('Invalid number of selection indices for the array', call. = FALSE)
  lapply(seq_len(nd), function(d) {
    if (identical(args[[d]], quote(expr = ))) return(c(1L, x$shape[d]))
    sel <- eval(args[[d]], env)
    if (is.null(sel)) return(c(1L, x$shape[d]))
    if (is.logical(sel)) sel <- which(sel)
    else if (any(sel < 0L)) sel <- setdiff(seq_len(x$shape[d]), abs(sel))
    sel <- .as_extent(sel)
    r <- range(sel)
    if (length(sel) != r[2L] - r[1L] + 1L || anyDuplicated(sel))
      stop('Indices must be consecutive', call. = FALSE)
    r
  })
}
