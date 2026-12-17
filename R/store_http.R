#' Zarr Store for HTTP access
#'
#' @description This class implements a Zarr HTTP store. With this class Zarr
#'   stores on web servers can be read. For Zarr v.2 HTTP stores there exists a
#'   standard for publishing arrays on the store, using consolidated metadata.
#'   This class will look for such metadata in the root of the store. If no
#'   consolidated metadata is found then a regular group or array is searched
#'   for. Note that if a group is found that there is no standard process to
#'   determine what arrays are available in the store and where they are located
#'   relative to the root. Typically such information is found in the attributes
#'   of the group and you are advised to inspect those attributes and refer to
#'   the documentation of the store publisher.
#'
#'   This class performs no sanity checks on any of the arguments passed to the
#'   methods, for performance reasons. Since this class should be accessed
#'   through group and array objects, it is up to that code to ensure that
#'   arguments are valid, in particular keys and prefixes.
#' @docType class
#' @export
zarr_httpstore <- R6::R6Class('zarr_httpstore',
  inherit = zarr_store,
  cloneable = FALSE,
  private = list(
    .base_url = '.',          # The root of the zarr store as an URL to a server
    .metadata = list(),       # The metadata of the object at the root of the store
    .nodes    = character(0), # Character vector of group and variable paths, but without the leading slash

    # Request an item from the HTPP store by key. The key must be fully formed
    # to start from the base URL of the store. The content item of the response
    # is returned as a raw vector.
    request = function(key, byte_range = NULL) {
      url <- paste(private$.base_url, key, sep = '/')

      if (is.null(byte_range)) {
        req <- curl::curl_fetch_memory(url)
        ok <- req$status_code == 200L
      } else {
        h <- curl::new_handle()

        if (length(byte_range) == 1L) {
          if (byte_range >= 0L) {
            range_str <- paste0("bytes=", byte_range, "-")
          } else {
            range_str <- paste0("bytes=-", abs(byte_range))
          }
        } else {
          # Convert exclusive end to inclusive
          range_str <- paste0("bytes=", byte_range[1L], "-", byte_range[2L] - 1L)
        }

        curl::handle_setheaders(h, "Range" = range_str)
        req <- curl::curl_fetch_memory(url, handle = h)
        ok <- req$status_code %in% c(200L, 206L)  # 206 = Partial Content
      }

      if (ok)
        req$content
      else if (req$status_code == 404L)
        NULL
      else
        stop(paste("Error", req$status_code, "on key", key), call. = FALSE) # nocov
    }
  ),
  public = list(
    #' @description Create an instance of this class.
    #'
    #'   HTTP stores are read-only. Currently two types of Zarr store can be
    #'   accessed. A Zarr v.2 consolidated metadata file at the root of the
    #'   store (immediately below the URL) can identify a hierarchy of groups
    #'   and arrays. Alternatively, a store with a group or a single array,
    #'   either v.2 or v.3.
    #' @param url The path to the HTTP store to be opened. The URL may use UTF-8
    #'   code points.
    #' @return An instance of this class.
    initialize = function(url) {
      if (!requireNamespace('curl'))
        stop('Must install package "curl" for this functionality', call. = FALSE) # nocov

      private$.base_url <- sub('/*$', '', url)

      # First attempt: Locate Zarr v.3 array or group
      meta <- private$request('zarr.json')
      if (!is.null(meta)) {
        meta <- .parse_metadata(rawToChar(meta))
        format <- meta$zarr_format
        if (is.null(format) || format != 3L)
          stop('Incompatible "zarr_format" found in the store:', format %||% '(null)', call. = FALSE) # nocov
      } else {
        # Second attempt: Retrieve the consolidated metadata
        meta <- private$request('.zmetadata')
        if (!is.null(meta)) {
          meta <- .parse_metadata(rawToChar(meta))
          if (meta$zarr_consolidated_format != 1L)
            stop('Unsupported version of consolidated metadata', call. = FALSE) # nocov

          format <- meta$metadata$.zgroup$zarr_format
          if (is.null(format) || format != 2L)
            stop('Incompatible "zarr_format" found in the store:', format %||% '(null)', call. = FALSE) # nocov

          # The groups and arrays in the store as node paths
          private$.nodes <- unique(sub('/\\.z[a-z]+$', '', names(meta$metadata)))
          private$.nodes <- private$.nodes[!startsWith(private$.nodes, '.z')]
        } else {
          # Final attempt: Locate Zarr v.2 group or array
          meta <- private$request('.zarray')
          if (is.null(meta))
            meta <- private$request('.zgroup')
          if (is.null(meta))
            stop('No compatible store found at ', url, call. = FALSE)
          meta <- .parse_metadata(rawToChar(meta))
          format <- meta$zarr_format
          if (is.null(format) || format != 2L)
            stop('Incompatible "zarr_format" found in the store:', format %||% '(null)', call. = FALSE) # nocov
        }
      }
      private$.metadata <- meta

      super$initialize(read_only = TRUE, version = format)
      private$.supports_deletes <- FALSE
      private$.supports_listing <- FALSE
      private$.supports_writes <- FALSE

    },

    #' @description Print a brief summary of the HTTP store to the console. This
    #'   will use `cli` if available.
    brief = function() {
      super$brief()
      if (is.list(Zarr.options$zarr_theme)) {
        this_div <- cli::cli_div(theme = Zarr.options$zarr_theme)
        cli::cli_alert_info('{.label URL:} {.url {private$.base_url}}')
        cli::cli_end()
      } else cat('URL       :', private$.base_url, '\n')
    },

    #' @description Check if a key exists in the store. The key can point to a
    #'   group, an array, or a metadata file. This check is only relevant for
    #'   HTTP stores with consolidated metadata. In other cases the single group
    #'   or array will be at the root.
    #' @param key Character string. The key that the store will be searched for.
    #' @return `TRUE` if argument `key` is found, `FALSE` otherwise.
    exists = function(key) {
      if (is.null(private$.metadata$zarr_consolidated_format))
        key == '/'
      else
        key %in% private$.nodes || key %in% names(private$.metadata$metadata)
    },

    #' @description Clearing the store is not supported.
    #' @return `FALSE`.
    clear = function() {
      FALSE
    },

    #' @description Removing a key from the store is not supported.
    #' @param key Ignored.
    #' @return `FALSE`.
    erase = function(key) {
      FALSE
    },

    #' @description Removing keys from the store is not supported.
    #' @param prefix Ignored.
    #' @return `FALSE`.
    erase_prefix = function(prefix) {
      FALSE
    },

    #' @description Retrieve all keys and prefixes with a given prefix and which
    #'   do not contain the character "/" after the given prefix. In other
    #'   words, this retrieves all the nodes in the store below the node
    #'   indicated by the prefix.
    #' @param prefix Character string. The prefix whose nodes to list.
    #' @return A character array with all keys found in the store immediately
    #'   below the `prefix`, both for groups and arrays.
    list_dir = function(prefix) {
      # FIXME: Test that the keys are indeed nodes, i.e. have a file 'zarr.json', '.zgroup' or '.zarray'.
      if (length(private$.nodes)) {
        if (nzchar(prefix)) {
          keys <- private$.nodes[startsWith(private$.nodes, prefix)]
          keys <- substr(keys, nchar(prefix) + 1L, nchar(keys))
        } else
          keys <- private$.nodes
        # Keep only the first path component
        unique(sub("/.*", "", keys))
      } else character(0)
    },

    #' @description Retrieve all keys and prefixes with a given prefix.
    #' @param prefix Character string. The prefix whose nodes to list.
    #' @return A character vector with all paths found in the store below the
    #'   `prefix` location, both for groups and arrays.
    list_prefix = function(prefix) {
      # FIXME: Test that the keys are indeed nodes, i.e. have a file 'zarr.json'.
      if (is.null(private$.metadata$zarr_consolidated_format))
        character(0)
      else {
        nm <- names(private$.metadata$metadata)
        keys <- nm[startsWith(nm, prefix)]
        if (length(keys)) paste0('/', keys) else character(0)
      }
    },

    #' @description Storing a `(key, value)` pair is not supported.
    #' @param key Ignored.
    #' @param value Ignored.
    #' @return Self, invisibly.
    set = function(key, value) {
      invisible(self)
    },

    #' @description Storing a `(key, value)` pair is not supported.
    #' @param key Ignored.
    #' @param value Ignored.
    #' @return Self, invisibly.
    set_if_not_exists = function(key, value) {
      invisible(self)
    },

    #' @description Retrieve the value associated with a given key.
    #' @param key Character string. The key for which to get data.
    #' @param prototype Ignored. The only buffer type that is supported maps
    #'   directly to an R raw vector.
    #' @param byte_range If `NULL`, all data associated with the key is
    #'   retrieved. If a single positive integer, all bytes starting from a
    #'   given byte offset to the end of the object are returned. If a single
    #'   negative integer, the final bytes are returned. If an integer vector of
    #'   length 2, request a specific range of bytes where the end is exclusive.
    #'   If the range ends after the end of the object, the entire remainder of
    #'   the object will be returned. If the given range is zero-length or
    #'   starts after the end of the object, an error will be returned.
    #' @return A raw vector with the data pointed at by the key.
    get = function(key, prototype = NULL, byte_range = NULL) {
      private$request(key, byte_range)
    },

    #' @description Retrieve the values of several keys concurrently.
    #' @param keys Character vector of keys.
    #' @return A list as long as `keys` with a raw vector for each key, or
    #'   `NULL` for a key that is not present in the store.
    get_many = function(keys) {
      .fetch_urls(paste(private$.base_url, keys, sep = '/'))
    },

    #' @description Retrieve the metadata document of the node at the location
    #'   indicated by the `prefix` argument. The metadata will always be
    #'   presented to the caller in the Zarr v.3 format. Attributes, if present,
    #'   will be added.
    #' @param prefix The prefix of the node whose metadata document to retrieve.
    #' @return A list with the metadata, or `NULL` if the prefix is not pointing
    #'   to a Zarr group or array.
    get_metadata = function(prefix) {
      if (private$.version == 3L) {
        # v.3: the root node is known, other nodes are read by their prefix
        if (prefix %in% c('', '/')) return(private$.metadata)
        raw <- private$request(paste0(prefix, 'zarr.json'))
        return(if (!is.null(raw)) .parse_metadata(rawToChar(raw)))
      }

      # v.2
      if (is.null(private$.metadata$zarr_consolidated_format)) {
        # Store holds a single array
        atts <- private$request('.zattrs')
        if (!is.null(atts))
          atts <- .parse_metadata(rawToChar(atts))
        meta <- private$metadata_v2_to_v3(private$.metadata, atts)
      } else {
        # Consolidated metadata
        nm <- names(private$.metadata$metadata)
        if (prefix == '/') prefix <- ''
        m <- paste0(prefix, '.zgroup')
        if (!(m %in% nm)) {
          m <- paste0(prefix, '.zarray')
          if (!(m %in% nm)) return(NULL)
        }
        meta <- private$metadata_v2_to_v3(private$.metadata$metadata[[m]])

        # Add any attributes
        m <- paste0(prefix, '.zattrs')
        if (m %in% nm) {
          atts <- private$.metadata$metadata[[m]]
          if (length(atts))
            meta$attributes <- atts
        }
      }
      meta
    },

    #' @description Setting metadata is not supported.
    #' @param prefix Ignored.
    #' @param metadata Ignored.
    #' @return Self, invisible
    set_metadata = function(prefix, metadata) {
      invisible(self)
    },

    #' @description Test if `path` is pointing to a Zarr group.
    #' @param path The path to test.
    #' @return `TRUE` if the `path` points to a Zarr group, `FALSE` otherwise.
    is_group = function(path) {
      meta <- self$get_metadata(.path2prefix(path))
      if (is.null(meta)) FALSE
      else if (meta$node_type == 'group') TRUE
      else FALSE
    },

    #' @description Creating a new group in the store is not supported.
    #' @param path,name Ignored.
    #' @return An error indicating that the group could not be created.
    create_group = function(path, name) {
      stop('Cannot write new objects to a Zarr HTTP store', call. = FALSE) # nocov
    },

    #' @description Creating a new array in the store is not supported.
    #' @param parent,name,metadata Ignored.
    #' @return An error indicating that the array could not be created.
    create_array = function(parent, name, metadata) {
      stop('Cannot write new objects to a Zarr HTTP store', call. = FALSE) # nocov
    }
  ),
  active = list(
    #' @field friendlyClassName (read-only) Name of the class for printing.
    friendlyClassName = function(value) {
      if (missing(value))
        'HTTP store'
    },

    #' @field root (read-only) The root of the HTTP store, identical to its URL.
    root = function(value) {
      if (missing(value))
        private$.base_url
    },

    #' @field uri (read-only) The URI of the store location.
    uri = function(value) {
      if (missing(value))
        private$.base_url
    },

    #' @field separator (read-only) The default chunk separator of the store,
    #'   usually a slash '/'.
    separator = function(value) {
      if (missing(value))
        private$.chunk_sep
    }
  )
)
