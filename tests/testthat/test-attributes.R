test_that("set_attribute: Adding scalar and array attributes", {
  z <- as_zarr(array(runif(10), c(5, 2)), 'my_data')
  node <- z[['/my_data']]

  # Simple scalar attributes
  node$set_attribute("simple_str", "hello")
  expect_equal(node$attributes[["simple_str"]], "hello")

  node$set_attribute("simple_int", 42L)
  expect_equal(node$attributes[["simple_int"]], 42L)

  node$set_attribute("simple_dbl", 3.14)
  expect_equal(node$attributes[["simple_dbl"]], 3.14)

  node$set_attribute("simple_lgl", TRUE)
  expect_equal(node$attributes[["simple_lgl"]], TRUE)

  # Overwrite existing
  node$set_attribute("simple_str", "world")
  expect_equal(node$attributes[["simple_str"]], "world")

  # Atomic vector attributes
  node$set_attribute("vec_chr", c("a", "b", "c"))
  expect_equal(node$attributes[["vec_chr"]], c("a", "b", "c"))

  node$set_attribute("vec_int", 1:5)
  expect_equal(node$attributes[["vec_int"]], 1:5)

  node$set_attribute("vec_dbl", c(1.1, 2.2, 3.3))
  expect_equal(node$attributes[["vec_dbl"]], c(1.1, 2.2, 3.3))

  node$set_attribute("vec_lgl", c(TRUE, FALSE, TRUE))
  expect_equal(node$attributes[["vec_lgl"]], c(TRUE, FALSE, TRUE))

  # Nested path creates intermediate nodes
  node$set_attribute("a/b/c", "deep")
  expect_equal(node$attributes[["a"]][["b"]][["c"]], "deep")

  # Sibling at same level
  node$set_attribute("a/b/d", "sibling")
  expect_equal(node$attributes[["a"]][["b"]][["c"]], "deep")
  expect_equal(node$attributes[["a"]][["b"]][["d"]], "sibling")

  # New branch off existing parent
  node$set_attribute("a/e", "branch")
  expect_equal(node$attributes[["a"]][["b"]][["c"]], "deep")
  expect_equal(node$attributes[["a"]][["e"]], "branch")

  # Named list as attribute (JSON object)
  obj <- list(name = "proj", version = 1L, active = TRUE)
  node$set_attribute("my_obj", obj)
  expect_equal(node$attributes[["my_obj"]], obj)

  # Nested named list
  nested <- list(outer = list(inner = list(value = 42L)))
  node$set_attribute("nested_obj", nested)
  expect_equal(node$attributes[["nested_obj"]][["outer"]][["inner"]][["value"]], 42L)

  # Overwrite scalar with nested path
  node$set_attribute("x", "scalar")
  node$set_attribute("x/y", "new")
  expect_equal(node$attributes[["x"]][["y"]], "new")
})

test_that("append_array_attribute", {
  z <- as_zarr(array(runif(10), c(5, 2)), 'my_data')
  node <- z[['/my_data']]

  node$append_array_attribute("arr", "first")
  expect_equal(node$attributes[["arr"]], list("first"))

  # Appends to end by default"
  node$append_array_attribute("arr", "second")
  node$append_array_attribute("arr", "third")
  expect_equal(node$attributes[["arr"]], list("first", "second", "third"))

  # after = 0 prepends
  node$append_array_attribute("arr", "zeroth", after = 0L)
  expect_equal(node$attributes[["arr"]], list("zeroth", "first", "second", "third"))

  # after = n inserts at position
  node$append_array_attribute("arr", "inserted", after = 1L)
  expect_equal(node$attributes[["arr"]], list("zeroth", "inserted", "first", "second", "third"))

  # Array of named lists (JSON array of objects)
  conv1 <- list(name = "proj", uuid = "aaa-111")
  conv2 <- list(name = "cs",   uuid = "bbb-222")
  conv3 <- list(name = "ref",  uuid = "ccc-333")

  node$append_array_attribute("zarr_conventions", conv1)
  node$append_array_attribute("zarr_conventions", conv2)
  node$append_array_attribute("zarr_conventions", conv3, after = 0L)

  atts <- node$attributes[["zarr_conventions"]]
  expect_equal(length(atts), 3L)
  expect_equal(atts[[1L]], conv3)
  expect_equal(atts[[2L]], conv1)
  expect_equal(atts[[3L]], conv2)

  # Nested path
  node$append_array_attribute("a/b/arr", "x")
  node$append_array_attribute("a/b/arr", "y")
  expect_equal(node$attributes[["a"]][["b"]][["arr"]], list("x", "y"))

  # Errors on named list target
  node$set_attribute("obj", list(key = "val"))
  expect_error(node$append_array_attribute("obj", "x"), "not an array")

  # Modify field inside array element
  node$append_array_attribute("arr", list(a = 1L, b = 2L), after = 0L)

  node$set_attribute("arr/1/a", 99L)
  expect_equal(node$attributes[["arr"]][[1L]][["a"]], 99L)
  expect_equal(node$attributes[["arr"]][[1L]][["b"]], 2L)   # untouched

  # Add new field inside array element
  node$append_array_attribute("arr", list(a = 1L))
  node$append_array_attribute("arr", list(a = 2L))

  node$set_attribute("arr/2/b", "new")
  expect_equal(node$attributes[["arr"]][[2L]][["b"]], "new")
  expect_equal(node$attributes[["arr"]][[1L]][["b"]], 2L)  # untouched

  # Deep nesting through multiple arrays
  node$append_array_attribute("outer", list(inner = list("x", "y")))
  node$set_attribute("outer/1/inner/2", "z")
  expect_equal(node$attributes[["outer"]][[1L]][["inner"]][[2L]], "z")
  expect_equal(node$attributes[["outer"]][[1L]][["inner"]][[1L]], "x")  # untouched

  # Atomic vector element via index
  node$set_attribute("vec", c("a", "b", "c"))
  node$set_attribute("vec/2", "B")
  expect_equal(node$attributes[["vec"]][[2L]], "B")
})

test_that("delete_attribute", {
  z <- as_zarr(array(runif(10), c(5, 2)), 'my_data')
  node <- z[['/my_data']]

  # Simple scalar
  node$set_attribute("to_delete", "bye")
  node$set_attribute("to_keep", "hi")
  node$delete_attribute("to_delete")
  expect_null(node$attributes[["to_delete"]])
  expect_equal(node$attributes[["to_keep"]], "hi")

  # Absent attribute is silent
  expect_silent(node$delete_attribute("does_not_exist"))

  # Nested named attribute
  node$set_attribute("a/b/c", "deep")
  node$set_attribute("a/b/d", "sibling")
  node$delete_attribute("a/b/c")
  expect_null(node$attributes[["a"]][["b"]][["c"]])
  expect_equal(node$attributes[["a"]][["b"]][["d"]], "sibling")

  # Intermediate node removes subtree
  node$set_attribute("a/b/c", "x")
  node$set_attribute("a/b/d", "y")
  node$set_attribute("a/e",   "z")
  node$delete_attribute("a/b")
  expect_null(node$attributes[["a"]][["b"]])
  expect_equal(node$attributes[["a"]][["e"]], "z")

  # Entire array
  node$append_array_attribute("arr", "a")
  node$append_array_attribute("arr", "b")
  node$delete_attribute("arr")
  expect_null(node$attributes[["arr"]])

  # Array element by index
  node$append_array_attribute("arr", "a")
  node$append_array_attribute("arr", "b")
  node$append_array_attribute("arr", "c")
  node$delete_attribute("arr/2")
  expect_equal(node$attributes[["arr"]], list("a", "c"))

  # Out-of-range index is silent
  node$append_array_attribute("arr", "a")
  expect_silent(node$delete_attribute("arr/99"))
  expect_equal(node$attributes[["arr"]], list("a", "c", "a"))

  # Field inside array element
  node$delete_attribute('arr')
  node$append_array_attribute("arr", list(a = 1L, b = 2L))
  node$append_array_attribute("arr", list(a = 3L, b = 4L))
  node$delete_attribute("arr/1/b")
  expect_null(node$attributes[["arr"]][[1L]][["b"]])
  expect_equal(node$attributes[["arr"]][[1L]][["a"]], 1L)   # untouched
  expect_equal(node$attributes[["arr"]][[2L]], list(a = 3L, b = 4L))  # untouched

  # Deeply nested through multiple arrays
  node$append_array_attribute("outer", list(inner = list(list(x = 1L, y = 2L),
                                                         list(x = 3L, y = 4L))))
  node$delete_attribute("outer/1/inner/1/y")
  expect_null(node$attributes[["outer"]][[1L]][["inner"]][[1L]][["y"]])
  expect_equal(node$attributes[["outer"]][[1L]][["inner"]][[1L]][["x"]], 1L)
  expect_equal(node$attributes[["outer"]][[1L]][["inner"]][[2L]], list(x = 3L, y = 4L))

  # Last attribute removes attributes entry
  node$delete_attribute("to_keep")
  node$delete_attribute("a")
  node$delete_attribute("arr")
  node$delete_attribute("outer")
  expect_null(node$metadata[["attributes"]])
})

test_that("round-trip: set then delete restores original state", {
  z <- as_zarr(array(runif(10), c(5, 2)), 'my_data')
  node <- z[['/my_data']]

  original <- node$attributes
  node$set_attribute("tmp/nested", "value")
  node$delete_attribute("tmp")
  expect_equal(node$attributes, original)

  # meta_dirty flag: set on write, cleared on save
  # Assumes access to private$.meta_dirty via node$.__enclos_env__$private
  p <- node$.__enclos_env__$private
  expect_true(p$.meta_dirty)
  node$set_attribute("x", 1L)
  expect_true(p$.meta_dirty)
  node$save()
  expect_false(p$.meta_dirty)
})

# ==== JSON arrays held in vectors =============================================

test_that("delete_attribute: element of an array held in a vector", {
  node <- create_zarr()$root
  node$set_attribute("vec", c("a", "b", "c"))
  node$delete_attribute("vec/2")
  expect_equal(node$attribute("vec"), c("a", "c"))
  node$delete_attribute("vec/5")
  expect_equal(node$attribute("vec"), c("a", "c"))
})

test_that("delete_attribute: a single remaining element stays an array", {
  node <- create_zarr()$root
  node$set_attribute("vec", c(1L, 2L))
  node$delete_attribute("vec/1")
  expect_equal(node$attribute("vec"), I(2L))
  expect_equal(as.character(jsonlite::toJSON(node$attributes, auto_unbox = TRUE)), '{"vec":[2]}')
})

test_that("delete_attribute: element of an array held in a vector inside an array", {
  node <- create_zarr()$root
  node$set_attribute("outer", list(c("a", "b"), "c"))
  node$delete_attribute("outer/1/2")
  expect_equal(node$attribute("outer"), list(I("a"), "c"))
})

test_that("delete_attribute: no deletion into a single value", {
  node <- create_zarr()$root
  node$set_attribute("s", "abc")
  node$delete_attribute("s/1")
  node$delete_attribute("s/x/y")
  expect_equal(node$attribute("s"), "abc")
  node$set_attribute("arr", list("a", "b"))
  node$delete_attribute("arr/1/x")
  expect_equal(node$attribute("arr"), list("a", "b"))
})

test_that("append_array_attribute: array held in a vector", {
  node <- create_zarr()$root
  node$set_attribute("vec", c("a", "b"))
  node$append_array_attribute("vec", "c")
  expect_equal(node$attribute("vec"), list("a", "b", "c"))
  node$set_attribute("one", I("x"))
  node$append_array_attribute("one", "y", after = 0L)
  expect_equal(node$attribute("one"), list("y", "x"))
  node$set_attribute("s", "abc")
  expect_error(node$append_array_attribute("s", "x"), "not an array")
})

test_that("set_attribute: element of a single-element array marked with I()", {
  node <- create_zarr()$root
  node$set_attribute("one", I("x"))
  node$set_attribute("one/2", "y")
  expect_equal(node$attribute("one"), list("x", "y"))
})

# ==== Metadata documents ======================================================

test_that("local store writes NULL as JSON null", {
  fn <- tempfile(fileext = ".zarr")
  on.exit(unlink(fn, recursive = TRUE))
  z <- create_zarr(fn)
  z$root$set_attribute("arr", list("a", NULL, list(b = 1L)))
  z$root$save()
  json <- jsonlite::fromJSON(file.path(fn, "zarr.json"), simplifyVector = FALSE)
  expect_equal(json$attributes$arr, list("a", NULL, list(b = 1L)))
  expect_equal(open_zarr(fn)$root$attribute("arr"), list("a", NULL, list(b = 1L)))
})

test_that("metadata is read as UTF-8, whatever the locale", {
  # {"t":"té"} as UTF-8 bytes, read from a store without an encoding mark
  txt <- rawToChar(as.raw(c(0x7b, 0x22, 0x74, 0x22, 0x3a, 0x22, 0x74, 0xc3, 0xa9, 0x22, 0x7d)))
  meta <- .parse_metadata(txt)
  expect_equal(Encoding(meta$t), "UTF-8")
  expect_equal(meta$t, "té")
})

test_that("non-ASCII attributes survive writing to and reading from a store", {
  fn <- tempfile(fileext = ".zarr")
  on.exit(unlink(fn, recursive = TRUE))
  z <- create_zarr(fn)
  z$root$set_attribute("title", "Température de surface, 海表温度")
  z$root$save()
  expect_equal(open_zarr(fn)$root$attribute("title"), "Température de surface, 海表温度")
})

# ==== JSON arrays with a single element =======================================

test_that("a JSON array with a single element is read marked with I()", {
  meta <- .parse_metadata('{"a": ["x"], "b": "x", "c": [1, 2], "d": [{"e": [5]}], "f": [null], "g": [[1]]}')
  expect_identical(meta$a, I("x"))
  expect_identical(meta$b, "x")
  expect_identical(meta$c, 1:2)
  expect_identical(meta$d[[1L]]$e, I(5L))
  expect_identical(meta$f, I(NA))
  expect_identical(meta$g, matrix(1L, 1L, 1L))
})

test_that("a JSON array with a single element is written as an array again", {
  json <- '{"a":["x"],"b":"x","d":[{"e":[5]}],"f":[null],"g":[[1]]}'
  meta <- .parse_metadata(json)
  expect_equal(as.character(jsonlite::toJSON(meta, auto_unbox = TRUE, null = "null")), json)
})

test_that("single-element arrays survive saving a node again", {
  fn <- tempfile(fileext = ".zarr")
  on.exit(unlink(fn, recursive = TRUE))
  z <- as_zarr(1:10, "v", fn)
  z$root$set_attribute("one", list("x"))
  z$root$save()

  z2 <- open_zarr(fn)
  z2$root$set_attribute("other", 1L)
  z2$root$save()
  z2[["/v"]]$set_attribute("other", 1L)
  z2[["/v"]]$save()

  root <- jsonlite::fromJSON(file.path(fn, "zarr.json"), simplifyVector = FALSE)
  expect_equal(root$attributes$one, list("x"))
  v <- jsonlite::fromJSON(file.path(fn, "v", "zarr.json"), simplifyVector = FALSE)
  expect_equal(v$shape, list(10L))
  expect_equal(as.vector(open_zarr(fn)[["/v"]][]), 1:10)
})

test_that("metadata with NaN and Infinity is corrected and marked", {
  meta <- .parse_metadata('{"fill_value": NaN, "low": -Inf, "high": Inf, "x": [1]}')
  expect_identical(meta$fill_value, "NaN")
  expect_identical(meta$low, "-Infinity")
  expect_identical(meta$high, "Infinity")
  expect_identical(meta$x, I(1L))
})
