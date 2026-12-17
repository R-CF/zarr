# Tests for the convention agents and for domain registration.

# Theme management for printing
thm <- Zarr.options$zarr_theme

# ==== zarr_convention (base class) ============================================

test_that("convention base class exposes its identity", {
  cv <- zarr_convention$new("test", "https://example.org/schema.json", "0000-1111")
  expect_equal(cv$name, "test")
  expect_equal(cv$schema, "https://example.org/schema.json")
  expect_equal(cv$uuid, "0000-1111")
  cv$spec <- "https://example.org/spec"
  cv$description <- "A test convention"
  expect_equal(cv$spec, "https://example.org/spec")
  expect_equal(cv$description, "A test convention")
  expect_null(cv$set())
  expect_equal(cv$as_list(), list())
  expect_null(cv$clear())
})

test_that("register() adds a full or brief entry to zarr_conventions", {
  cv <- zarr_convention_uom$new()
  atts <- cv$register(list(other = 1))
  expect_equal(atts$other, 1)
  expect_length(atts$zarr_conventions, 1L)
  expect_equal(atts$zarr_conventions[[1L]],
               list(schema_url = cv$schema, spec_url = cv$spec, uuid = cv$uuid,
                    name = "uom", description = cv$description))

  brief <- zarr_convention_ref$new()$register(list(), brief = TRUE)
  expect_equal(names(brief$zarr_conventions[[1L]]), c("schema_url", "name"))
})

test_that("register() does not add the same convention twice", {
  uom <- zarr_convention_uom$new()
  ref <- zarr_convention_ref$new()
  atts <- uom$register(list())
  atts <- ref$register(atts)
  atts <- uom$register(atts)
  expect_length(atts$zarr_conventions, 2L)
})

test_that("register() accepts existing entries without a uuid", {
  ref <- zarr_convention_ref$new()
  atts <- list(zarr_conventions = list(list(schema_url = "https://example.org/other/schema.json", name = "other")))
  expect_length(ref$register(atts)$zarr_conventions, 2L)
})

test_that("register() matches a brief entry by its schema_url", {
  ref <- zarr_convention_ref$new()
  atts <- ref$register(list(), brief = TRUE)
  expect_length(ref$register(atts, brief = TRUE)$zarr_conventions, 1L)
  expect_length(ref$register(atts)$zarr_conventions, 1L)
})

test_that("ref registers the description required by its schema", {
  atts <- zarr_convention_ref$new()$register(list())
  expect_equal(atts$zarr_conventions[[1L]]$description, "External Reference Convention")
})

test_that("zarr_conventions() lists the supported conventions", {
  cv <- zarr_conventions()
  expect_s3_class(cv, "data.frame")
  expect_setequal(cv$name, c("ref", "uom"))
  expect_equal(cv$uuid[cv$name == "uom"], zarr_convention_uom$new()$uuid)
})

# ==== Convention registry =====================================================

# Two conventions that are not registered by any package
cv_a <- zarr_convention$new("conv_a", "https://example.org/a/schema.json", "aaaa-0001")
cv_b <- zarr_convention$new("conv_b", "https://example.org/b/schema.json", "bbbb-0002")

test_that("zarr registers its own conventions under owner 'zarr'", {
  cv <- zarr_conventions(details = TRUE)
  expect_equal(cv$owner[cv$name %in% c("ref", "uom")], c("zarr", "zarr"))
})

test_that("default zarr_conventions() columns are unchanged", {
  # geozarr 0.4.0 (CRAN) rbind()s this data.frame with its own conventions
  # table in .onLoad(): any other column breaks loading of that package.
  expect_named(zarr_conventions(), c("name", "schema", "uuid"))
  gz <- data.frame(name = "cs", schema = "s", uuid = "u", spec = "p")
  zc <- zarr_conventions()
  zc$spec <- NA_character_
  expect_no_error(rbind(gz, zc))
})

test_that("zarr_conventions(details = TRUE) adds spec, description and owner", {
  cv <- zarr_conventions(details = TRUE)
  expect_named(cv, c("name", "schema", "uuid", "spec", "description", "owner"))
  ref <- zarr_convention_ref$new()
  expect_equal(cv$spec[cv$name == "ref"], ref$spec)
  expect_equal(cv$description[cv$name == "ref"], ref$description)
})

test_that("zarr_register_conventions() adds conventions with their owner", {
  on.exit(zarr_unregister_conventions("pkg"))
  n <- nrow(zarr_conventions())
  expect_null(zarr_register_conventions("pkg", list(cv_a, cv_b)))
  cv <- zarr_conventions(details = TRUE)
  expect_equal(nrow(cv), n + 2L)
  expect_equal(cv$owner[cv$uuid %in% c("aaaa-0001", "bbbb-0002")], c("pkg", "pkg"))
})

test_that("zarr_unregister_conventions() removes only that owner's conventions", {
  on.exit({ zarr_unregister_conventions("pkg1"); zarr_unregister_conventions("pkg2") })
  zarr_register_conventions("pkg1", list(cv_a))
  zarr_register_conventions("pkg2", list(cv_b))
  zarr_unregister_conventions("pkg1")
  cv <- zarr_conventions(details = TRUE)
  expect_false("conv_a" %in% cv$name)
  expect_equal(cv$owner[cv$name == "conv_b"], "pkg2")
  expect_true(all(c("ref", "uom") %in% cv$name))
})

test_that("zarr_unregister_conventions() ignores unknown and invalid owners", {
  n <- nrow(zarr_conventions())
  expect_null(zarr_unregister_conventions("nobody"))
  expect_null(zarr_unregister_conventions(1))
  expect_equal(nrow(zarr_conventions()), n)
})

test_that("a convention registered by another owner warns and keeps the first owner", {
  on.exit(zarr_unregister_conventions("pkg"))
  expect_warning(zarr_register_conventions("pkg", list(zarr_convention_ref$new(), cv_a)),
                 "Convention 'ref' is already registered by 'zarr'")
  cv <- zarr_conventions(details = TRUE)
  expect_equal(sum(cv$name == "ref"), 1L)
  expect_equal(cv$owner[cv$name == "ref"], "zarr")
  expect_equal(cv$owner[cv$name == "conv_a"], "pkg")
})

test_that("re-registering by the same owner is silently skipped", {
  on.exit(zarr_unregister_conventions("pkg"))
  zarr_register_conventions("pkg", list(cv_a))
  n <- nrow(zarr_conventions())
  expect_no_warning(zarr_register_conventions("pkg", list(cv_a)))
  expect_equal(nrow(zarr_conventions()), n)
})

test_that("a convention without uuid is identified by its schema", {
  on.exit({ zarr_unregister_conventions("pkg1"); zarr_unregister_conventions("pkg2") })
  nouuid <- zarr_convention$new("conv_c", "https://example.org/c/schema.json", "")
  zarr_register_conventions("pkg1", list(nouuid))
  expect_warning(zarr_register_conventions("pkg2",
                   list(zarr_convention$new("conv_c2", "https://example.org/c/schema.json", ""))),
                 "already registered by 'pkg1'")
})

test_that("zarr_register_conventions() validates its arguments", {
  expect_error(zarr_register_conventions("", list(cv_a)), "`owner` must be a character string")
  expect_error(zarr_register_conventions(c("a", "b"), list(cv_a)), "`owner` must be a character string")
  expect_error(zarr_register_conventions(1, list(cv_a)), "`owner` must be a character string")
  expect_error(zarr_register_conventions("pkg", cv_a), "list of `zarr_convention` instances")
  expect_error(zarr_register_conventions("pkg", list(cv_a, "x")), "list of `zarr_convention` instances")
  expect_false("conv_a" %in% zarr_conventions()$name)
})

# ==== zarr_convention_uom =====================================================

test_that("uom defaults to unity in UCUM 2.2", {
  expect_equal(zarr_convention_uom$new()$as_list(), list(ucum = list(version = "2.2", unit = "1")))
})

test_that("uom set() with unit only keeps the default version", {
  uom <- zarr_convention_uom$new()
  uom$set("K")
  expect_equal(uom$as_list(), list(ucum = list(version = "2.2", unit = "K")))
})

test_that("uom set() with all arguments, then clear()", {
  uom <- zarr_convention_uom$new()
  uom$set("m/s", "2.1", "wind speed")
  expect_equal(uom$as_list(),
               list(ucum = list(version = "2.1", unit = "m/s"), description = "wind speed"))
  uom$clear()
  expect_equal(uom$as_list(), list(ucum = list(version = "2.2", unit = "1")))
})

test_that("uom set() validates its arguments", {
  uom <- zarr_convention_uom$new()
  expect_error(uom$set(1), "`unit` must be a character string")
  expect_error(uom$set("K", ""), "`version` must be a character string")
  expect_error(uom$set("K", "2.2", 3), "`description` must be a character string")
})

# ==== zarr_convention_ref =====================================================

test_that("ref with a node only", {
  ref <- zarr_convention_ref$new()
  ref$set("../lat")
  expect_equal(ref$as_list(), list(node = "../lat"))
})

test_that("ref with node, uri and attribute", {
  ref <- zarr_convention_ref$new()
  ref$set("/grp/lat", uri = "https://example.org/other.zarr", attribute = "/units")
  expect_equal(ref$as_list(),
               list(uri = "https://example.org/other.zarr", node = "/grp/lat", attribute = "/units"))
})

test_that("ref accepts escaped JSON pointer tokens", {
  ref <- zarr_convention_ref$new()
  ref$set("lat", attribute = "/a~1b/c~0d")
  expect_equal(ref$as_list()$attribute, "/a~1b/c~0d")
  expect_equal(ref$.__enclos_env__$private$parse_json_pointer("/a~1b/c~0d"), c("a/b", "c~d"))
  expect_equal(ref$.__enclos_env__$private$parse_json_pointer(""), character(0))
})

test_that("ref set() validates its arguments", {
  ref <- zarr_convention_ref$new()
  expect_error(ref$set(""), "`node` must be a character string")
  expect_error(ref$set("lat", uri = 1), "`uri` must be a character string")
  expect_error(ref$set("lat", attribute = "units"), "must be empty or start with")
  expect_error(ref$set("lat", attribute = "/a~2"), "Invalid reference token")
  expect_error(ref$set("lat", attribute = 1), "single character string")
})

test_that("ref set() requires a relative node without uri", {
  ref <- zarr_convention_ref$new()
  expect_error(ref$set("/lat"), "relative path when `uri` is not given")
})

test_that("ref set() requires an absolute node with uri", {
  ref <- zarr_convention_ref$new()
  expect_error(ref$set("lat", uri = "https://example.org/a.zarr"), "absolute path when `uri` is given")
})

test_that("ref set() replaces all previous fields", {
  ref <- zarr_convention_ref$new()
  ref$set("/grp/lat", uri = "https://example.org/a.zarr", attribute = "/units")
  ref$set("../lat")
  expect_equal(ref$as_list(), list(node = "../lat"))
})

test_that("ref set() leaves fields unchanged on error", {
  ref <- zarr_convention_ref$new()
  ref$set("../lat")
  expect_error(ref$set("/lat"))
  expect_equal(ref$as_list(), list(node = "../lat"))
})

test_that("ref set() returns self invisibly", {
  ref <- zarr_convention_ref$new()
  expect_invisible(ref$set("../lat"))
  expect_identical(ref$set("../lat"), ref)
})

test_that("ref as_list() requires a node, also after clear()", {
  ref <- zarr_convention_ref$new()
  expect_error(ref$as_list(), "`node` field must be set")
  ref$set("/lat", uri = "https://example.org/a.zarr")
  ref$clear()
  expect_error(ref$as_list(), "`node` field must be set")
})

# ==== Domains =================================================================

# A domain that claims every group called "special" and leaves everything else
# to the generic classes.
special_group <- R6::R6Class("special_group",
  inherit = zarr_group,
  cloneable = FALSE,
  public = list(
    initialize = function(name, metadata, parent) {
      super$initialize(name, metadata, parent, no_create_check = TRUE)
      private$.domain <- "special"
    }
  )
)
special_domain <- R6::R6Class("special_domain",
  inherit = zarr_domain,
  cloneable = FALSE,
  public = list(
    initialize = function() super$initialize("special"),
    build = function(name, metadata, parent, store) {
      if (name == "special" && metadata$node_type == "group")
        special_group$new(name, metadata, parent)
      else FALSE
    }
  )
)

test_that("domain base class properties", {
  d <- special_domain$new()
  expect_equal(d$name, "special")
  expect_true(d$can_read)
  expect_true(d$can_write)
})

test_that("registered domain builds the nodes it claims", {
  fn <- tempfile(fileext = ".zarr")
  z <- create_zarr(fn)
  z$add_group("/", "special")
  z$add_group("/", "plain")

  zarr_register_domain(special_domain$new())
  on.exit(zarr_unregister_domain("special"))
  expect_true("special" %in% names(zarr_domains()))

  z2 <- open_zarr(fn)
  expect_s3_class(z2[["/special"]], "special_group")
  expect_false(inherits(z2[["/plain"]], "special_group"))
  Zarr.options$zarr_theme <- NULL
  expect_output(print(z2[["/special"]]), "Domain    : special")
})

test_that("cli print() of a domain node shows the domain", {
  skip_if_not_installed("cli")
  Zarr.options$zarr_theme <- thm
  fn <- tempfile(fileext = ".zarr")
  create_zarr(fn)$add_group("/", "special")
  zarr_register_domain(special_domain$new())
  on.exit(zarr_unregister_domain("special"))
  out <- cli_out(print(open_zarr(fn)[["/special"]]))
  expect_true(any(grepl("Domain    : special", out, fixed = TRUE)))
})

special_array <- R6::R6Class("special_array",
  inherit = zarr_array,
  cloneable = FALSE,
  public = list(
    initialize = function(name, metadata, parent) {
      super$initialize(name, metadata, parent, no_create_check = TRUE)
      private$.domain <- "special"
    }
  )
)

test_that("print() of a domain array shows the domain", {
  Zarr.options$zarr_theme <- NULL
  z <- create_zarr()
  meta <- z$add_array("/", "a", define_array("int32", 3L))$metadata
  a <- special_array$new("a", meta, z$root)
  expect_output(print(a), "Domain    : special")
})

test_that("cli print() of a domain array shows the domain", {
  skip_if_not_installed("cli")
  Zarr.options$zarr_theme <- thm
  z <- create_zarr()
  meta <- z$add_array("/", "a", define_array("int32", 3L))$metadata
  a <- special_array$new("a", meta, z$root)
  out <- cli_out(print(a))
  expect_true(any(grepl("Domain    : special", out, fixed = TRUE)))
})

test_that("unregistered domain no longer builds nodes", {
  fn <- tempfile(fileext = ".zarr")
  create_zarr(fn)$add_group("/", "special")
  zarr_register_domain(special_domain$new())
  zarr_unregister_domain("special")
  expect_false("special" %in% names(zarr_domains()))
  expect_false(inherits(open_zarr(fn)[["/special"]], "special_group"))
})

test_that("zarr_register_domain() registers conventions under the domain name", {
  on.exit(zarr_unregister_domain("special"))
  zarr_register_domain(special_domain$new(), conventions = list(cv_a))
  cv <- zarr_conventions(details = TRUE)
  expect_equal(cv$owner[cv$name == "conv_a"], "special")
})

test_that("zarr_unregister_domain() removes the domain's conventions", {
  zarr_register_domain(special_domain$new(), conventions = list(cv_a))
  zarr_unregister_domain("special")
  expect_false("conv_a" %in% zarr_conventions()$name)
  expect_true(all(c("ref", "uom") %in% zarr_conventions()$name))
})

test_that("zarr_register_domain() without conventions registers none", {
  on.exit(zarr_unregister_domain("special"))
  n <- nrow(zarr_conventions())
  zarr_register_domain(special_domain$new())
  expect_equal(nrow(zarr_conventions()), n)
})

test_that("zarr_register_domain() ignores objects that are not domains", {
  n <- length(zarr_domains())
  zarr_register_domain(list(name = "fake"))
  expect_length(zarr_domains(), n)
})

Zarr.options$zarr_theme <- thm
