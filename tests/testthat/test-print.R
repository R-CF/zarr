# Tests for print(), str() and hierarchy() output, and for reading attributes
# back by path. Output is matched with regular expressions rather than
# snapshots so these tests also run where snapshots are skipped.
#
# This file tests the plain-text output; the cli output is tested in
# test-print-cli.R. make_tree() is in helper-print.R.

# ==== zarr object =============================================================
thm <- Zarr.options$zarr_theme
Zarr.options$zarr_theme <- NULL

test_that("print() of a zarr object in memory", {
  z <- make_tree()
  expect_output(print(z), "<Zarr>")
  expect_output(print(z), "Store     : Memory store - version 3")
  expect_output(print(z), "Arrays    : 2")
  out <- capture.output(print(z))
  expect_false(any(grepl("Location", out)))
})

test_that("print() of a zarr object on the file system adds location and size", {
  z <- make_tree(tempfile(fileext = ".zarr"))
  expect_output(print(z), "Location  :")
  expect_output(print(z), "Total size: [0-9.]+ (Bytes|KB)")
})

test_that("print() of an uninitialised zarr object", {
  z <- zarr$new(zarr_memorystore$new())
  expect_output(print(z), "Arrays    : \\(uninitialised\\)")
  expect_output(z$hierarchy(), "\\(uninitialised\\)")
})

test_that("print() of a single-array store", {
  z <- as_zarr(1:10)
  expect_output(print(z), "Arrays    : 1 \\(single array store\\)")
})

test_that("hierarchy() draws the tree", {
  out <- capture.output(make_tree()$hierarchy())
  expect_match(out[1L], "<Zarr hierarchy>")
  expect_true(any(grepl("/ \\(root group\\)", out)))
  expect_true(any(grepl("├ ☰ grp", out)))      # first of two children
  expect_true(any(grepl("│ └ ☰ sub|│ ├ ☰ sub", out)))
  expect_true(any(grepl("└ ⌗ a \\[4, 6\\]$", out)))  # last child of root, with shape
})

test_that("hierarchy() of a single-array store", {
  expect_output(as_zarr(1:10)$hierarchy(), "\\(root array\\)")
})

test_that("hierarchy() shows dimension names of arrays", {
  meta <- define_array("int32", c(2L, 3L))$metadata()
  meta$dimension_names <- c("y", "x")
  z <- create_zarr()
  z$add_array("/", "a", meta)
  expect_output(z$hierarchy(), "└ ⌗ a \\[y = 2, x = 3\\]")
})

test_that("save_to() reports progress when verbose", {
  out <- capture.output(make_tree()$save_to(tempfile(fileext = ".zarr"), verbose = TRUE))
  expect_true(any(grepl('^Created group "grp"', out)))
  expect_true(any(grepl('^Copying array "a" \\([12]/2\\)$', out)))
})

test_that("str() of a zarr object", {
  expect_output(str(make_tree()), "Zarr object with 2 arrays")
  expect_output(str(as_zarr(1:10)), "Zarr object with 1 array$")
})

# ==== Stores ==================================================================

test_that("print() of a memory store", {
  s <- zarr_memorystore$new()
  expect_output(print(s), "<Zarr store>")
  expect_output(print(s), "Store     : Memory store - version 3")
})

test_that("print() of a local store shows location and size", {
  fn <- tempfile(fileext = ".zarr")
  z <- make_tree(fn)
  expect_output(print(z$store), "Store     : Local file system store - version 3")
  expect_output(print(z$store), "Location  :")
  expect_output(print(z$store), basename(fn), fixed = TRUE)
  expect_output(print(z$store), "Total size: [0-9.]+ (Bytes|KB)")
})

# ==== Groups ==================================================================

test_that("print() of a group lists sub-groups, arrays and attributes", {
  z <- make_tree()
  grp <- z[["/grp"]]
  grp$set_attribute("title", "A group")
  expect_output(print(grp), "<Zarr group> ☰ grp")
  expect_output(print(grp), "Path      : /grp")
  expect_output(print(grp), "Sub-groups: sub")
  expect_output(print(grp), "Arrays    : b")
  expect_output(print(grp), "Attributes")
  expect_output(print(z$root), "<Zarr group> ☰ \\[root\\]")
})

test_that("group hierarchy() starts at the group", {
  out <- capture.output(make_tree()[["/grp"]]$hierarchy())
  expect_match(out[1L], "<Zarr hierarchy> /grp")
})

test_that("str() of groups", {
  z <- make_tree()
  expect_output(str(z[["/grp"]]), "Zarr group with 1 array and 1 sub-group")
  expect_output(str(z$root), "Zarr group with 1 array and 1 sub-group")
  z$add_group("/", "extra")
  expect_output(str(z$root), "Zarr group with 1 array and 2 sub-groups")
  expect_output(str(z[["/grp/sub"]]), "Zarr group without arrays or sub-groups")
})

test_that("count_arrays() counts recursively or not", {
  z <- make_tree()
  expect_equal(z$root$count_arrays(), 2L)
  expect_equal(z$root$count_arrays(recursive = FALSE), 1L)
  expect_equal(z[["/grp/sub"]]$count_arrays(), 0L)
})

# ==== Arrays ==================================================================

test_that("print() of an array", {
  a <- make_tree()[["/a"]]
  expect_output(print(a), "<Zarr array> .* a")
  expect_output(print(a), "Data type : float64")
  expect_output(print(a), "Shape     : 4 6\n")
  expect_output(print(a), "Chunking  : 2 3")
})

test_that("print() of an array shows dimension names", {
  meta <- define_array("int32", c(2L, 3L))$metadata()
  meta$dimension_names <- c("y", "x")
  a <- create_zarr()$add_array("/", "a", meta)
  expect_output(print(a), "Shape     : 2 3 \\[y, x\\]")
})

test_that("print() of a scalar array", {
  b <- make_tree()[["/grp/b"]]
  expect_output(print(b), "Shape     : \\(scalar\\)")
  expect_output(print(b), "Chunking  : \\(scalar\\)")
})

test_that("str() of an array", {
  expect_output(str(make_tree()[["/a"]]), "Zarr array: \\[float64\\] shape \\[4, 6\\] chunk \\[2, 3\\]")
})

# ==== Attributes ==============================================================

test_that("print() shows nested, list and vector attributes", {
  a <- make_tree()[["/a"]]
  a$set_attribute("units", "K")
  a$set_attribute("valid_range", c(0, 100))
  a$set_attribute("flags", list(1, 2, 3))
  a$set_attribute("source/model", "EC-Earth3")
  a$set_attribute("source/run", 1L)
  a$append_array_attribute("history", list(step = "regrid"))
  a$append_array_attribute("history", "plain note")
  out <- capture.output(print(a))
  expect_true(any(grepl("^units *: K$", out)))
  expect_true(any(grepl("^valid_range *: \\[0, 100\\]$", out)))
  expect_true(any(grepl("^flags *: \\[1, 2, 3\\]$", out)))
  expect_true(any(grepl("^source *:$", out)))
  expect_true(any(grepl("^  model *: EC-Earth3$", out)))
  expect_true(any(grepl("^history *:$", out)))
  expect_true(any(grepl("^  \\[1\\]$", out)))
  expect_true(any(grepl("^    step *: regrid$", out)))
  expect_true(any(grepl("^    plain note$", out)))
})

test_that("print() itemises a string array that is too wide", {
  a <- make_tree()[["/a"]]
  hist <- c("2026-12-20T11:41:07Z cf2zarr 0.1.0: Converted netCDF file \"tasmax.nc\" to Zarr",
            "Wed Oct 02 10:14:23 2024: ncks -d time,0,29 tasmax_NAM-44_day.nc tasmax.nc")
  a$set_attribute("history", hist)
  out <- capture.output(print(a))
  expect_true(any(grepl("^history *:$", out)))
  expect_true(any(grepl("^  \\[1\\]$", out)))
  expect_true(any(grepl("^    Wed Oct 02", out)))
})

test_that("print() itemises a long list of strings, keeps a short one inline", {
  a <- make_tree()[["/a"]]
  hist <- c("2026-12-20T11:41:07Z cf2zarr 0.1.0: Converted netCDF file \"tasmax.nc\" to Zarr",
            "Wed Oct 02 10:14:23 2024: ncks -d time,0,29 tasmax_NAM-44_day.nc tasmax.nc")
  a$set_attribute("history", as.list(hist))
  a$set_attribute("names", list("x", "y"))
  out <- capture.output(print(a))
  expect_true(any(grepl("^  \\[2\\]$", out)))
  expect_true(any(grepl("^names *: \\[x, y\\]$", out)))
})

test_that("print_attributes() flags unsaved edits", {
  a <- make_tree()[["/a"]]
  a$set_attribute("units", "K")
  expect_output(a$print_attributes(dirty = TRUE), "Attributes \\(\\*\\)")
  expect_silent(create_zarr()$root$print_attributes())
})

test_that("print_attributes() limits the top-level entries", {
  out <- capture.output(make_atts()$print_attributes(max_attributes = 2))
  expect_true(any(grepl("^units *: K$", out)))
  expect_true(any(grepl("^  model *: EC-Earth3$", out)))
  expect_true(any(grepl("^  run *: 1$", out)))
  expect_false(any(grepl("history", out)))
  expect_identical(out[length(out)], "... 1 more not shown")
})

test_that("print_attributes() limits every level separately", {
  a <- make_atts()
  a$delete_attribute("units")
  out <- capture.output(a$print_attributes(max_attributes = 1))
  expect_identical(out, c("", "Attributes", "source:", "  model: EC-Earth3",
                          "  ... 1 more not shown", "... 1 more not shown"))
})

test_that("print_attributes() limits the items of an array of objects", {
  out <- capture.output(make_atts()$print_attributes(max_attributes = 1, root = "history"))
  expect_identical(out, c("", "Attributes", "history:", "  [1]", "    step: regrid",
                          "  ... 1 more not shown"))
})

test_that("print_attributes() prints everything within the limit", {
  a <- make_atts()
  for (n in c(3, Inf)) {
    out <- capture.output(a$print_attributes(max_attributes = n))
    expect_true(any(grepl("^    plain note$", out)))
    expect_false(any(grepl("not shown", out)))
  }
})

test_that("print_attributes() uses the max_attributes option", {
  old <- Zarr.options$max_attributes
  on.exit(Zarr.options$max_attributes <- old)
  Zarr.options$max_attributes <- 2
  a <- make_atts()
  expect_output(a$print_attributes(), "\\.\\.\\. 1 more not shown")
  expect_output(print(a), "\\.\\.\\. 1 more not shown")
  expect_false(any(grepl("not shown", capture.output(a$print_attributes(max_attributes = 3)))))
})

test_that("print() passes arguments on to print_attributes()", {
  z <- make_tree()
  z$root$set_attribute("title", "test")
  z$root$set_attribute("source/model", "EC-Earth3")
  for (x in list(z, z$root)) {
    expect_output(print(x, max_attributes = 1), "\\.\\.\\. 1 more not shown")
    out <- capture.output(print(x, root = "source"))
    expect_true(any(grepl("^source *:$", out)))
    expect_false(any(grepl("title", out)))
  }
  out <- capture.output(print(make_atts(), root = "source/run"))
  expect_identical(out[length(out)], "source/run: 1")
})

test_that("print() of objects without attributes accepts arguments", {
  a <- make_tree()[["/a"]]
  expect_output(print(a$data_type, 1), "float64")
  expect_output(print(a$codecs[[1L]], 1))
})

test_that("print_attributes() prints the tree below an object", {
  out <- capture.output(make_atts()$print_attributes(root = "source"))
  expect_true(any(grepl("^source *:$", out)))
  expect_true(any(grepl("^  model *: EC-Earth3$", out)))
  expect_true(any(grepl("^  run *: 1$", out)))
  expect_false(any(grepl("units|history", out)))
})

test_that("print_attributes() prints a nested leaf and an array item", {
  a <- make_atts()
  expect_identical(capture.output(a$print_attributes(root = "source/model")),
                   c("", "Attributes", "source/model: EC-Earth3"))
  out <- capture.output(a$print_attributes(root = "history/1"))
  expect_true(any(grepl("^history/1:$", out)))
  expect_true(any(grepl("^  step *: regrid$", out)))
  expect_false(any(grepl("plain note", out)))
})

test_that("print_attributes() limits the tree below an entry", {
  out <- capture.output(make_atts()$print_attributes(max_attributes = 1, root = "source"))
  expect_identical(out, c("", "Attributes", "source:", "  model: EC-Earth3",
                          "  ... 1 more not shown"))
})

test_that("print_attributes() prints nothing for a root that does not exist", {
  a <- make_atts()
  expect_silent(a$print_attributes(root = "source/nope"))
  expect_silent(a$print_attributes(root = "/"))
  expect_silent(create_zarr()$root$print_attributes(root = "units"))
})

test_that("attribute() retrieves values by path", {
  a <- make_tree()[["/a"]]
  a$set_attribute("source/model", "EC-Earth3")
  a$append_array_attribute("history", list(step = "regrid"))
  a$append_array_attribute("history", list(step = "mask"))
  expect_equal(a$attribute("source/model"), "EC-Earth3")
  expect_equal(a$attribute("history/2/step"), "mask")
  expect_equal(a$attribute("/source//model"), "EC-Earth3")
})

test_that("attribute() returns NULL for anything that is not there", {
  a <- make_tree()[["/a"]]
  expect_null(a$attribute("units"))                 # no attributes at all
  a$set_attribute("source/model", "EC-Earth3")
  a$append_array_attribute("history", list(step = "regrid"))
  expect_null(a$attribute(""))
  expect_null(a$attribute("missing"))
  expect_null(a$attribute("source/model/deeper"))
  expect_null(a$attribute("history/5"))
  expect_null(a$attribute("history/0"))
})

test_that("delete_attribute() on a node without attributes is a no-op", {
  a <- make_tree()[["/a"]]
  a$delete_attribute("units")
  expect_null(a$attributes)
  a$set_attribute("units", "K")
  a$delete_attribute("")
  expect_equal(a$attributes, list(units = "K"))
})

test_that("delete_attribute() ignores paths through non-list values", {
  a <- make_tree()[["/a"]]
  a$set_attribute("units", "K")
  a$append_array_attribute("history", "plain note")
  a$delete_attribute("units/deeper")
  a$delete_attribute("history/1/deeper")
  expect_equal(a$attributes, list(units = "K", history = list("plain note")))
})

Zarr.options$zarr_theme <- thm
