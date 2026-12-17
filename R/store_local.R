#' Zarr Store for the Local File System
#'
#' @description This class implements a Zarr store for the local file system.
#'   With this class Zarr stores on devices accessible through the local file
#'   system can be read and written to. This includes locally attached drives,
#'   removable media, NFS mounts, etc.
#'
#'   The chunking pattern is to locate all the chunks of an array in a single
#'   directory. That means that chunks have names like "c0.0.0" in the array
#'   directory.
#'
#'   This class performs no sanity checks on any of the arguments passed to the
#'   methods, for performance reasons. Since this class should be accessed
#'   through group and array objects, it is up to that code to ensure that
#'   arguments are valid, in particular keys and prefixes.
#' @references
#'   https://zarr-specs.readthedocs.io/en/latest/v3/stores/filesystem/index.html
#' @docType class
#' @export
zarr_localstore <- R6::R6Class('zarr_localstore',
  inherit = zarr_store,
  cloneable = FALSE,
  private = list(
    .root = '.',    # The root of the zarr store as a file system path

    fs_rename = function(old_rel, new_rel) {
      if (private$.read_only)
        stop('Cannot write to a read-only Zarr store', call. = FALSE)
      old_fp <- file.path(private$.root, old_rel)
      new_fp <- file.path(private$.root, new_rel)
      parent <- dirname(new_fp)
      if (!dir.exists(parent)) dir.create(parent, recursive = TRUE, mode = '0771')
      if (file.exists(new_fp) || dir.exists(new_fp)) unlink(new_fp, recursive = TRUE)
      file.rename(old_fp, new_fp)
      invisible(self)
    }
  ),
  public = list(
    #' @description Create an instance of this class.
    #'
    #'   If the root location does not exist, it will be created. The location
    #'   on the file system must be writable by the process creating the store.
    #'   The store is not yet functional in the sense that it is just an empty
    #'   directory. Write a root group with `.$create_group('/', '')` or an
    #'   array with `.$create_array('/', '', metadata)` for a single-array store
    #'   before any other operations on the store.
    #'
    #'   If the root location does exist on the file system it must be a valid
    #'   Zarr store, as determined by the presence of a "zarr.json" file. It is
    #'   an error to try to open a Zarr store on an existing location where this
    #'   metadata file is not present.
    #' @param root The path to the local store to be created or opened. The path
    #'   may use UTF-8 code points. Following the Zarr specification, it is
    #'   recommended that the root path has an extension of ".zarr" to easily
    #'   identify the location as a Zarr store. When creating a file store, the
    #'   root directory cannot already exist.
    #' @param read_only Flag to indicate if the store is opened read-only.
    #'   Default `FALSE`.
    #' @return An instance of this class.
    initialize = function(root, read_only = FALSE) {
      root <- suppressWarnings(normalizePath(uri_to_path(root)))
      root <- sub('/*$', '', root)

      if (dir.exists(root)) {
        # Opening an existing store
        if (!file.exists(meta_path <- file.path(root, 'zarr.json')))
          if (!file.exists(meta_path <- file.path(root, '.zgroup')))
            if (!file.exists(meta_path <- file.path(root, '.zarray')))
              stop('No Zarr store at the root location', call. = FALSE)
        meta <- .parse_metadata(rawToChar(readBin(meta_path, "raw", file.size(meta_path))))
        format <- meta$zarr_format
        if (is.null(format) || !(format == 3L || format == 2L))
          stop('Incompatible "zarr_format" found in the store:', format, call. = FALSE) # nocov
      } else {
        # Create a new store
        dir.create(root, recursive = TRUE, mode = '0771')
        format <- 3L
      }

      super$initialize(read_only, version = format)
      private$.root <- root
      private$.supports_consolidated_metadata <- FALSE
    },

    #' @description Print a brief summary of the local file system store to the
    #'   console. This will use `cli` if available.
    brief = function() {
      super$brief()
      size <- .size_string(sum(file.size(list.files(private$.root, full.names = TRUE, recursive = TRUE))))
      if (is.list(Zarr.options$zarr_theme)) {
        this_div <- cli::cli_div(theme = Zarr.options$zarr_theme)
        cli::cli_alert_info('{.label Location  :} {.file {private$.root}}')
        cli::cli_alert_info('{.label Total size:} {.text {size}}')
        cli::cli_end(this_div)
      } else {
        cat('Location  :', private$.root, '\n')
        cat('Total size:', size, '\n')
      }
    },

    #' @description Check if a key exists in the store. The key can point to a
    #'   group, an array, or a chunk.
    #' @param key Character string. The key that the store will be searched for.
    #' @return `TRUE` if argument `key` is found, `FALSE` otherwise.
    exists = function(key) {
      file.exists(file.path(private$.root, key))
    },

    #' @description Clear the store. Remove all keys and values from the store.
    #'   WARNING: Invoking this method deletes affected files on the file system
    #'   and this action can not be undone.
    #' @return `TRUE` if the operation proceeded, `FALSE` otherwise.
    clear = function() {
      if (private$.read_only)
        FALSE
      else {
        unlink(paste0(private$.root, '/*'), recursive = TRUE)
        TRUE
      }
    },

    #' @description Remove a key from the store. The key must point to an array
    #'   chunk or an empty group. The location of the key and all of its values
    #'   are removed.
    #' @param key Character string. The key to remove from the store.
    #' @return `TRUE` if the operation proceeded, `FALSE` otherwise.
    erase = function(key) {
      if (private$.read_only)
        FALSE
      else {
        fp <- file.path(private$.root, key)
        dirs <- length(list.dirs(fp))
        if (dirs > 1L)
          FALSE
        else
          unlink(fp, recursive = TRUE) == 0
      }
    },

    #' @description Remove all keys in the store that begin with a given prefix.
    #'   The last location in the prefix is preserved while all keys below are
    #'   removed from the store. Any metadata extensions added to the group
    #'   pointed to by the prefix will be deleted as well - only a basic
    #'   group-identifying metadata file will remain.
    #' @param prefix Character string. The prefix to groups or arrays to remove
    #'   from the store, including in child groups.
    #' @return `TRUE` if the operation proceeded, `FALSE` otherwise.
    erase_prefix = function(prefix) {
      if (private$.read_only)
        FALSE
      else {
        unlink(file.path(private$.root, paste0(prefix, '*')), recursive = TRUE)
        if (self$version == 3L)
          jsonlite::write_json(list(zarr_format = 3, node_type = 'group'),
                               path = file.path(private$.root, paste0(prefix, 'zarr.json')),
                               auto_unbox = TRUE, pretty = TRUE, digits = NA, null = 'null')
        else
          jsonlite::write_json(list(zarr_format = 2),
                               path = file.path(private$.root, paste0(prefix, '.zgroup')),
                               auto_unbox = TRUE, pretty = TRUE, digits = NA, null = 'null')
        TRUE
      }
    },

    #' @description Retrieve all keys and prefixes with a given prefix and which
    #'   do not contain the character "/" after the given prefix. In other
    #'   words, this retrieves all the nodes in the store below the node
    #'   indicated by the prefix.
    #' @param prefix Character string. The prefix whose nodes to list.
    #' @return A character array with all keys found in the store immediately
    #'   below the `prefix`, both for groups and arrays.
    list_dir = function(prefix) {
      keys <- list.dirs(file.path(private$.root, prefix), full.names = FALSE, recursive = FALSE)
      # FIXME: Test that the keys are indeed nodes, i.e. have a file 'zarr.json'.
      keys
    },

    #' @description Retrieve all keys and prefixes with a given prefix.
    #' @param prefix Character string. The prefix whose nodes to list.
    #' @return A character vector with all paths found in the store below the
    #'   `prefix` location, both for groups and arrays.
    list_prefix = function(prefix) {
      keys <- list.dirs(file.path(private$.root, prefix), full.names = FALSE, recursive = TRUE)[-1L] # exclude prefix itself
      # FIXME: Test that the keys are indeed nodes, i.e. have a file 'zarr.json'.
      if (length(keys)) paste0('/', keys) else character(0)
    },

    #' @description Retrieve all chunk (and shard) keys stored for the array
    #'   at the given prefix. Used internally to support resizing and
    #'   promoting arrays.
    #' @param prefix The prefix of the array whose chunk keys to retrieve.
    #' @return A character vector of full store keys under `prefix`. This
    #'   may include keys that are not chunks, such as the metadata document
    #'   of the array; the chunking scheme of the array selects the chunk
    #'   keys.
    list_chunks = function(prefix) {
      base <- file.path(private$.root, prefix)
      if (!dir.exists(base)) return(character(0L))
      files <- list.files(base, recursive = TRUE, full.names = FALSE)
      files <- files[!(basename(files) %in% c('zarr.json', '.zarray', '.zattrs'))]
      paste0(prefix, files)
    },

    #' @description Rename a single key on the local file system. A thin
    #'   wrapper over `rename_prefix()` — a single chunk file is, as far as
    #'   the file system is concerned, no different from a directory.
    rename = function(old_key, new_key) {
      private$fs_rename(old_key, new_key)
    },

    #' @description Rename a whole subtree of the local file system in one
    #'   operation. Works identically whether `old_prefix` resolves to a
    #'   directory (an outer chunk-grid dimension) or to a single chunk file
    #'   (the innermost dimension) — both are just directory entries.
    rename_prefix = function(old_prefix, new_prefix) {
      private$fs_rename(old_prefix, new_prefix)
    },

    #' @description Store a `(key, value)` pair. The key points to a specific
    #'   file (shard or chunk of an array) in a store, rather than a group or an
    #'   array. The key must be relative to the root of the store (so not start
    #'   with a "/") and may be composite. It must include the name of the file.
    #'   An example would be "group/subgroup/array/c0.0.0". The group hierarchy
    #'   and the array must have been created before. If the `value` exists, it
    #'   will be overwritten.
    #' @param key The key whose value to set.
    #' @param value The value to set, a complete chunk of data, a `raw` vector.
    #' @return Self, invisibly, or an error.
    set = function(key, value) {
      if (private$.read_only)
        stop('Cannot write to a read-only Zarr store', call. = FALSE)
      fp <- file.path(private$.root, key)
      dir <- dirname(fp)
      if (!dir.exists(dir))
        dir.create(dir, recursive = TRUE, mode = '0770')
      f <- file(fp, 'w+b')
      on.exit(close(f))
      writeBin(value, f)
      invisible(self)
    },

    #' @description Store a `(key, value)` pair. The key points to a specific
    #'   file (shard or chunk of an array) in a store, rather than a group or an
    #'   array. The key must be relative to the root of the store (so not start
    #'   with a "/") and may be composite. It must include the name of the file.
    #'   An example would be "group/subgroup/array/c0.0.0". The group hierarchy
    #'   and the array must have been created before. If the `key` exists,
    #'   nothing will be written.
    #' @param key The key whose value to set.
    #' @param value The value to set, a complete chunk of data.
    #' @return Self, invisibly, or an error.
    set_if_not_exists = function(key, value) {
      if (private$.read_only)
        stop('Cannot write to a read-only Zarr store', call. = FALSE)
      fp <- file.path(private$.root, key)
      if (!file.exists(fp)) {
        dir <- dirname(fp)
        if (!dir.exists(dir))
          dir.create(dir, recursive = TRUE, mode = '0770')
        f <- file(fp, 'w+b')
        on.exit(close(f))
        writeBin(value, f)
      }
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
    #' @return An raw vector of data, or `NULL` if no data was found.
    get = function(key, prototype = NULL, byte_range = NULL) {
      # FIXME: Stop when key points to a zarr.json file
      f <- file.path(self$root, key)
      if (!file.exists(f)) return(NULL)

      sz <- file.info(f)$size
      if (is.null(byte_range)) {
        start <- 0L
        n <- sz
      } else {
        start <- byte_range[1L]
        if (start > sz)
          stop('Byte-range of request is invalid', call. = FALSE) # nocov
        if (length(byte_range) == 1L) {
          if (start >= 0L) {
            # Read to the end
            n <- sz - start
          } else {
            # Position from the end, read the rest
            start <- sz + start
            n <- sz - start
          }
        } else {
          n <- min(byte_range[2L], sz) - start
        }
      }
      if (n < 1L)
        stop('Byte-range of request is invalid', call. = FALSE) # nocov

      f <- file(f, 'rb')
      on.exit(close(f))
      if (start > 0L)
        seek(f, where = start, origin = 'start')
      raw <- readBin(f, what = 'raw', n = n)
      return(raw)
    },

    #' @description Retrieve the metadata document of the node at the location
    #'   indicated by the `prefix` argument. The metadata will always be
    #'   presented to the caller in the Zarr v.3 format.
    #' @param prefix The prefix of the node whose metadata document to retrieve.
    #' @return A list with the metadata, or `NULL` if the prefix is not pointing
    #'   to a Zarr group or array.
    get_metadata = function(prefix) {
      file_base <- if (prefix == '/') private$.root
                   else paste(private$.root, trimws(prefix, 'right', '/'), sep = '/')
      if (private$.version == 3L) {
        fn <- paste(file_base, 'zarr.json', sep = '/')
        if (file.exists(fn))
          .parse_metadata(rawToChar(readBin(fn, "raw", file.size(fn))))
        else
          NULL
      } else {
        # Version 2
        fn <- paste(file_base, '.zgroup', sep = '/')
        if (!file.exists(fn)) {
          fn <- paste(file_base, '.zarray', sep = '/')
          if (!file.exists(fn)) return(NULL)
        }
        meta <- .parse_metadata(rawToChar(readBin(fn, "raw", file.size(fn))))

        # Attributes
        fn <- paste(file_base, '.zattrs', sep = '/')
        atts <- if (file.exists(fn))
                  .parse_metadata(rawToChar(readBin(fn, "raw", file.size(fn))))
                else list()

        private$metadata_v2_to_v3(meta, atts)
      }
    },

    #' @description Set the metadata document of the node at the location
    #'   indicated by the `prefix` argument. The formatting of the metadata
    #'   should always use the Zarr v.3 format, it will be converted internally
    #'   if the store is Zarr v.2. If the metadata does not include an element
    #'
    #' @param prefix The prefix of the node whose metadata document to set.
    #' @param metadata The metadata to persist, either a `list` or an instance
    #' of [array_builder].
    #' @return Self, invisible
    set_metadata = function(prefix, metadata) {
      if (private$.read_only)
        stop('Cannot write to a read-only Zarr store', call. = FALSE)
      fn <- file.path(private$.root, paste0(prefix, 'zarr.json'))
      if (inherits(metadata, 'array_builder'))
        metadata <- metadata$metadata()
      if (private$.version == 2L)
        metadata <- private$metadata_v3_to_v2(metadata)
      metadata <- private$check_cke(metadata)
      if (metadata$node_type == 'array') {
        metadata$shape <- I(metadata$shape)
        metadata$chunk_grid$configuration$chunk_shape <- I(metadata$chunk_grid$configuration$chunk_shape)
        if (!is.null(metadata$dimension_names))
          metadata$dimension_names <- I(metadata$dimension_names)
      }
      jsonlite::write_json(metadata, fn, pretty = TRUE, auto_unbox = TRUE, digits = NA, null = 'null')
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

    #' @description Create a new group in the store under the specified path.
    #' @param parent The path to the parent group of the new group. Ignored when
    #'   creating a root group.
    #' @param name The name of the new group. This may be an empty string `""`
    #'   to create a root group. It is an error to supply an empty string if a
    #'   root group or array already exists.
    #' @return A list with the metadata of the group, or an error if the group
    #'   could not be created.
    create_group = function(parent, name) {
      if (private$.read_only)
        stop('Cannot write new objects to the Zarr store', call. = FALSE) # nocov

      if (!nzchar(name)) {
        # Create a root group
        fn <- file.path(private$.root, 'zarr.json')
        if (file.exists(fn))
          stop('Cannot create a root group in an existing Zarr store', call. = FALSE) # nocov
        meta <- list(zarr_format = 3, node_type = 'group')
        jsonlite::write_json(meta, path = fn, auto_unbox = TRUE, pretty = TRUE, digits = NA, null = 'null')
        return(meta)
      }

      if (!self$is_group(parent))
        stop('Path does not point to a Zarr group: ', parent, call. = FALSE) # nocov

      # Create the sub-group
      fp <- file.path(private$.root, parent, name)
      if (dir.create(fp, showWarnings = FALSE, recursive = FALSE, mode = '0771')) {
        meta <- list(zarr_format = 3, node_type = 'group')
        jsonlite::write_json(meta, path = file.path(fp, 'zarr.json'), auto_unbox = TRUE, pretty = TRUE, digits = NA, null = 'null')
        meta
      } else
        stop('Could not create a group at path: ', fp, call. = FALSE) # nocov
    },

    #' @description Create a new array in the store under the specified path to
    #'   the `parent` argument.
    #' @param parent The path to the parent group of the new array. Ignored when
    #'   creating a root array.
    #' @param name The name of the new array. This may be an empty string `""`
    #'   to create a root array. It is an error to supply an empty string if a
    #'   root group or array already exists.
    #' @param metadata A `list` with the metadata for the array. The list has to
    #'   be valid for array construction. Use the [array_builder] class to
    #'   create and or test for validity. An element "chunk_key_encoding" will
    #'   be added to the metadata if not already present or with a value other
    #'   than a dot "." or a slash "/".
    #' @return A list with the metadata of the array, or an error if the array
    #'   could not be created.
    create_array = function(parent, name, metadata) {
      if (private$.read_only)
        stop('Cannot write new objects to the Zarr store', call. = FALSE) # nocov

      metadata <- private$check_cke(metadata)
      if (metadata$node_type == 'array') {
        metadata$shape <- I(metadata$shape)
        metadata$chunk_grid$configuration$chunk_shape <- I(metadata$chunk_grid$configuration$chunk_shape)
        if (!is.null(metadata$dimension_names))
          metadata$dimension_names <- I(metadata$dimension_names)
      }

      if (!nzchar(name)) {
        # Create a root array
        fn <- file.path(private$.root, 'zarr.json')
        if (file.exists(fn))
          stop('Cannot create a root array in an existing Zarr store', call. = FALSE) # nocov
        jsonlite::write_json(metadata, path = fn, auto_unbox = TRUE, pretty = TRUE, digits = NA, null = 'null')
        return(metadata)
      }

      if (!self$is_group(parent))
        stop('Path does not point to a Zarr group: ', parent, call. = FALSE) # nocov

      # Create the array
      fp <- file.path(paste0(private$.root, parent), name)
      if (dir.create(fp, showWarnings = FALSE, recursive = FALSE, mode = '0771')) {
        jsonlite::write_json(metadata, path = file.path(fp, 'zarr.json'), auto_unbox = TRUE, pretty = TRUE, digits = NA, null = 'null')
        metadata
      } else
        stop('Could not create an array at path: ', fp, call. = FALSE) # nocov
    }
  ),
  active = list(
    #' @field friendlyClassName (read-only) Name of the class for printing.
    friendlyClassName = function(value) {
      if (missing(value))
        'Local file system store'
    },

    #' @field root (read-only) The root directory of the file system store.
    root = function(value) {
      if (missing(value))
        private$.root
    },

    #' @field uri (read-only) The URI of the store location.
    uri = function(value) {
      if (missing(value))
        path_to_uri(private$.root)
    },

    #' @field separator (read-only) The default chunk separator of the local
    #'   file store, usually a dot '.'.
    separator = function(value) {
      if (missing(value))
        private$.chunk_sep
    },

    supports_prefix_rename = function(value) {
      if (missing(value)) TRUE
    }
  )
)
