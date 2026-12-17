#' Zarr Hierarchy node
#'
#' @description This class implements a Zarr node. The node is an element in the
#'   hierarchy of the Zarr object. As per the Zarr specification, the node is
#'   either a group or an array. Thus, this class is the ancestor of the
#'   [zarr_group] and [zarr_array] classes. This class manages common features
#'   such as names, key, prefixes and paths, as well as the hierarchy between
#'   nodes and the [zarr_store] for persistent storage.
#'
#'   This class should never have to be instantiated or accessed directly.
#'   Instead, use instances of `zarr_group` or `zarr_array`. Function arguments
#'   are largely not checked, the group and array instances should do so prior
#'   to calling methods here. The big exception is checking the validity of node
#'   names.
#' @docType class
zarr_node <- R6::R6Class('zarr_node',
  inherit = zarr_object,
  cloneable = FALSE,
  private = list(
    # The parent `node` of this node. This value is `NULL` for the root node.
    .parent = NULL,

    # The store where this node and all of its contents are persisted.
    .store = NULL,

    # The metadata document of this node, a `list`. Flag if it has been edited.
    .metadata = list(),
    .meta_dirty = FALSE,

    # Name of the domain managing the node, if any. The name is set by the node
    # in the domain.
    .domain = '',

    # The glyph used for depicting the node when printing. Descendant classes
    # may override this to more easily identify different classes of nodes.
    .glyph = '#',

    # Print domain-specific details, if any. A domain can print any details for
    # a group or an array. Details are printed after the Zarr object details and
    # before the attributes. If printing details using text mode, domain
    # implementations should start with an empty line to create visual
    # separation between sections. For printing with `cli`, use should be made
    # of the theme set in this package. This implementation on the base class
    # prints nothing.
    print_details = function() {
      # Intentionally empty method
    },

    # Filter the attributes prior to printing. This is a private method that
    # descendant classes (e.g. in domains) can override to remove or add
    # attributes relevant to that class. The below base implementation simply
    # returns all attributes. Descendant classes should NOT MODIFY the
    # attributes of the node, only return a set of attributes that will be used
    # for printing or other presentation purposes.
    display_attributes = function() {
      private$.metadata[['attributes']]
    }
  ),
  public = list(
    #' @description Initialize a new node in a Zarr hierarchy.
    #' @param name The name of the node.
    #' @param metadata List with the metadata of the node.
    #' @param parent The parent node of this new node, either a [zarr_group] or
    #' a [zarr] instance.
    #' @return A new instance of this class.
    initialize = function(name, metadata, parent) {
      if (inherits(parent, 'zarr')) name <- ''
      super$initialize(name)

      private$.metadata <- metadata
      private$.parent <- parent
      private$.store <- parent$store
    },

    #' @description This method is called automatically after a Zarr store is
    #'   opened to allow for operations after the full hierarchy has been
    #'   established. This is a no-op here, descendant classes with specific
    #'   requirements should implement this method.
    #' @return Self, invisibly.
    post_open = function() {
      invisible(self)
    },

    #' @description Retrieve the relative path from the current node to the
    #'   indicated node or path. In the relative path parent nodes are indicated
    #'   with `..`, child nodes start with the child node name down to the
    #'   target node.
    #' @param to Either a `zarr_node` instance or a character string giving the
    #'   object to which the relative path reference is sought.
    #' @return A character string with the relative path from this node. If the
    #'   `to` argument is empty or points to this node '.' is returned. Note
    #'   that the relative path has no leading slash (as regular Zarr paths do).
    relative_path = function(to) {
      if (inherits(to, 'zarr_node')) to <- to$path
      to_parts <- strsplit(to, '/', fixed = TRUE)[[1L]][-1L]
      if (!length(to_parts)) return('.')
      if (any(to_parts %in% c('.', '..')))
        stop('Invalid `to` path: segments must be valid names', call. = FALSE)

      from_parts <- strsplit(self$path, '/', fixed = TRUE)[[1L]][-1L]

      n <- min(length(from_parts), length(to_parts))
      common <- 0L
      while (common < n && from_parts[common + 1L] == to_parts[common + 1L]) {
        common <- common + 1L
      }

      parts <- c(rep('..', length(from_parts) - common),
                 to_parts[seq_len(length(to_parts) - common) + common])
      if (!length(parts)) '.' else paste(parts, collapse = '/')
    },

    #' @description Retrieve the absolute path from the indicated relative path
    #'   from this node. In the relative path parent nodes are indicated with
    #'   `..`, child nodes start with the child node name down to the target
    #'   node.
    #' @param dest A character string giving the relative path to be made
    #'   absolute calculated from the current node.
    #' @return A character string with the absolute Zarr path from this node.
    absolute_path = function(dest) {
      dest_parts <- strsplit(dest, '/', fixed = TRUE)[[1L]]
      parts <- strsplit(self$path, '/', fixed = TRUE)[[1L]][-1L]

      for (seg in dest_parts) {
        if (seg == "..") {
          parts <- parts[-length(parts)]
        } else if (seg == ".") {
          # no-op
        } else {
          parts <- c(parts, seg)
        }
      }

      if (length(parts) == 0L) "/" else paste0("/", paste(parts, collapse = "/"))
    },

    #' @description Walk from the current node to a target node indicated by the
    #'   vector of relative path references. A call to this method moves one
    #'   step closer to the target node, followed by a call of this method on
    #'   the next node with the `node_names` vector with its first element
    #'   removed. The target is thus iteratively found by walking the Zarr
    #'   hierarchy. The method is called by `zarr_group$get_node()` and the `[[`
    #'   indexing method of `zarr`, which are both easier to work with than this
    #'   method.
    #' @param node_names A character vector of node names to walk. The first
    #'   element in the vector is resolved: a ".." value moves up to the parent
    #'   of the current node, all other values must resolve to a child of the
    #'   current node. The `node_names` vector is easily constructed from a
    #'   relative path to the target node using `strsplit(., "/", fixed = TRUE)[[1L]]`.
    #'   With an absolute path the first element ("") must be removed.
    #' @param create Logical, default `FALSE`. If `TRUE`, any child node in
    #'   `node_names` that does not exist is created as a new group.
    #' @return The `zarr_node` that is found when the `node_names` vector is
    #'   fully walked.
    #' @details A child node that the group does not know yet, e.g. because
    #'   the store cannot list its contents, is opened when the store has
    #'   metadata for it.
    #'
    #'   An error is raised when `node_names` walks above the root
    #'   node, when a child node does not exist and `create = FALSE`, or when
    #'   a node other than the last one in `node_names` is an array.
    walk_path = function(node_names, create = FALSE) {
      if (!length(node_names)) return(self)

      if (node_names[1L] == '..') {
        # The parent of the root node is the `zarr` object, not a node
        if (!inherits(private$.parent, 'zarr_node'))
          stop('Target Zarr node specified beyond the root node', call. = FALSE)
        private$.parent$walk_path(node_names[-1L], create)
      } else {
        # Node must be a zarr_group
        if (!inherits(self, 'zarr_group'))
          stop('Target Zarr node specifies a child node of an array', call. = FALSE)
        # A child that is not known yet, e.g. in a store that cannot list its
        # contents, is opened from its metadata in the store
        nm <- node_names[1L]
        child <- if (nm %in% names(private$.children))
                   self$children[[nm]]
                 else if (!is.null(meta <- private$.store$get_metadata(paste0(self$prefix, nm, '/'))))
                   .buildNode(nm, meta, self)
                 else if (create)
                   self$add_group(nm)
                 else
                   stop('Target Zarr node specifies non-existent child node', call. = FALSE)
        child$walk_path(node_names[-1L], create)
      }
    },

    #' @description Retrieve a specific attribute by path.
    #' @param name The name (path) of the attribute to retrieve, using `/` as
    #'   separator for nested attributes. Numeric path segments index into array
    #'   attributes (1-based), e.g. `"zarr_conventions/2/name"` retrieves the
    #'   `name` field of the second convention object.
    #' @return The attribute value, or `NULL` if not found.
    attribute = function(name) {
      super$attribute(private$.metadata[["attributes"]], name)
    },

    #' @description Add an attribute to the metadata of the object. If an
    #'   attribute `name` already exists, it will be overwritten.
    #' @param name The name of the attribute. The name may be a compound path,
    #'   relative to the "attributes" entry in the metadata, using a slash "/"
    #'   as path separator. Each of the elements in the path (between slashes)
    #'   must begin with a letter and be composed of letters, digits, and
    #'   underscores and can be at most 255 characters long. Missing path
    #'   elements will be created.
    #' @param value The value of the attribute. This can be of any supported
    #'   type, including a vector or list of values. In general, an attribute
    #'   should be a character value, a numeric value, a logical value, or a
    #'   short vector or list of any of these.
    #' @return Self, invisibly.
    set_attribute = function(name, value) {
      private$.metadata[["attributes"]] <-
        super$set_attribute(private$.metadata[["attributes"]], name, value)
      private$.meta_dirty <- TRUE
      invisible(self)
    },

    #' @description Append an attribute to an array in the metadata of the
    #'   object. If an attribute `name` already exists, it will be overwritten.
    #' @param name The name of the attribute. The name may be a compound path,
    #'   relative to the "attributes" entry in the metadata, using a slash "/"
    #'   as path separator. Each of the elements in the path (between slashes)
    #'   must begin with a letter and be composed of letters, digits, and
    #'   underscores and can be at most 255 characters long. Missing path
    #'   elements will be created.
    #' @param value The value of the attribute. This can be of any supported
    #'   type, including a vector or list of values. In general, an attribute
    #'   should be a character value, a numeric value, a logical value, or a
    #'   short vector or list of any of these.
    #' @param after A subscript, after which `value` is to be appended. The
    #'   default is `NULL`, meaning that `value` will be placed after the
    #'   existing values. Specifying `after = 0L` will place `value` before the
    #'   existing values.
    #' @return Self, invisibly.
    append_array_attribute = function(name, value, after = NULL) {
      private$.metadata[["attributes"]] <- # NOTE: Name of super is same as here but with different signature
        super$append_array_attribute(private$.metadata[["attributes"]], name, value, after)
      private$.meta_dirty <- TRUE
      invisible(self)
    },

    #' @description Delete an attribute or array element. If the attribute is
    #'   not present, this method simply returns.
    #' @param name Character. The name (path) of the attribute to delete, using
    #'   `/` as separator for nested attributes, e.g. `"first/second/my_att"`.
    #'   The `name` is relative to the `attributes` entry in the metadata of the
    #'   node. To target an element of a JSON array attribute, append the
    #'   1-based index as the path segment, e.g. `"first/second/my_arr/2"` to
    #'   delete the second element in the array, or
    #'   `"first/second/my_arr/2/description"` to delete only the `description`
    #'   field inside it. This nesting can be arbitrarily deep, including over
    #'   multiple JSON arrays.
    #' @return Self, invisibly.
    delete_attribute = function(name) {
      atts <- super$delete_attribute(private$.metadata[["attributes"]], name)
      if (length(atts))
        private$.metadata[["attributes"]] <- atts
      else
        private$.metadata["attributes"] <- NULL

      private$.meta_dirty <- TRUE
      invisible(self)
    },

    #' @description Persist any edits to the group or array to the store.
    save = function() {
      if (private$.meta_dirty) {
        private$.store$set_metadata(self$prefix, private$.metadata)
        private$.meta_dirty <- FALSE
      }
    }
  ),
  active = list(
    #' @field zarr (read-only) Retrieve the [zarr] object that manages this
    #'   node.
    zarr = function(value) {
      if (missing(value)) {
        if (inherits(private$.parent, 'zarr')) private$.parent
        else private$.parent$zarr
      }
    },

    #' @field parent The parent of the node. For a root node this returns the
    #'   `zarr` object, otherwise this `zarr_group` or `zarr_array` instance.
    #'   CAUTION: Setting the parent of a node can invalidate the Zarr hierarchy
    #'   - expert use only.
    parent = function(value) {
      if (missing(value))
        private$.parent
      else if (is.null(value) || inherits(value, 'zarr_node'))
        private$.parent <- value
    },

    #' @field store (read-only) The store of the node.
    store = function(value) {
      if (missing(value))
        private$.store
    },

    #' @field path (read-only) The path of this node, relative to the root node
    #'   of the hierarchy.
    path = function(value) {
      if (missing(value)) {
        if (nzchar(private$.name)) {
          pp <- private$.parent$path
          if (pp == '/') paste0('/', private$.name)
          else paste(pp, private$.name, sep = '/')
        } else '/'
      }
    },

    #' @field prefix (read-only) The prefix of this node, relative to the root
    #'   node of the hierarchy.
    prefix = function(value) {
      if (missing(value)) {
        if (nzchar(private$.name)) {
          pp <- private$.parent$prefix
          paste0(pp, private$.name, '/')
        } else ''
      }
    },

    #' @field metadata The metadata document of this node, a `list`. CAUTION:
    #'   Setting a list that is not properly describing this object will render
    #'   the object invalid.
    metadata = function(value) {
      if (missing(value))
        private$.metadata
      else {
        private$.metadata <- value
        private$.meta_dirty <- TRUE
      }
    },

    #' @field dirty Flag to indicate that there are unsaved edits in the node.
    #'   Such edits always concern the metadata and then in particular the
    #'   user-level attributes. Setting the field to `TRUE` will ensure that the
    #'   edits are saved to the Zarr store.
    dirty = function(value) {
      if (missing(value))
        private$.meta_dirty
      else if (is.logical(value))
        private$.meta_dirty <- value[1L]
    },

    #' @field attributes (read-only) Retrieve the list of attributes of this
    #'   object. Attributes can be added or modified with the `set_attribute()`
    #'   and `append_array_attribute()` methods or removed with the
    #'   `delete_attributes()` method.
    attributes = function(value) {
      if (missing(value))
        private$.metadata[['attributes']]
    }
  )
)
