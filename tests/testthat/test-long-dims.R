# Arrays with a dimension longer than .Machine$integer.max. Only the chunks that
# are touched exist, so these arrays take next to no space.

long_array <- function(shape, chunk_shape, name = 'long') {
  def <- define_array('int32', shape)
  while (length(def$codecs) > 1L && 'blosc' %in% def$codec_info$codec) def$remove_codec('blosc')
  def$chunk_shape <- chunk_shape
  create_zarr()$add_array('/', name, def)
}

test_that(".as_extent() is integer whenever the values fit", {
  expect_identical(.as_extent(c(3, 2147483647)), c(3L, .Machine$integer.max))
  expect_identical(.as_extent(c(3, 2147483648)), c(3, 2147483648))
  expect_identical(.as_extent(NA), NA_integer_)
})

test_that(".format_extent() never uses scientific notation", {
  expect_identical(.format_extent(c(1e5, 3.1e9)), c('100000', '3100000000'))
  expect_identical(.format_extent(100000L), '100000')
  expect_identical(.format_extent(list()), character(0))
})

test_that("long dimension: shape is double, chunk grid stays integer", {
  arr <- long_array(3.1e9, 1e6)
  expect_identical(arr$shape, 3.1e9)
  expect_identical(arr$chunking$grid, 3100L)
})

test_that("long dimension: write and read across a chunk boundary", {
  arr <- long_array(3.1e9, 1e6)
  arr[(3e9 - 4):(3e9 + 5)] <- 1:10
  expect_equal(arr[(3e9 - 4):(3e9 + 5)], 1:10)
  expect_setequal(arr$store$list_chunks('long/'), c('long/c.2999', 'long/c.3000'))
})

test_that("long dimension: chunk keys are not in scientific notation", {
  arr <- long_array(3.1e9, 1e4)
  arr[1e9 + 1:3] <- 1:3
  expect_true(arr$store$exists('long/c.100000'))
  expect_equal(arr[1e9 + 1:3], 1:3)
})

test_that("long dimension: grid with more chunks than the integer range", {
  arr <- long_array(c(3.1e9, 2), c(1, 2))
  arr[3e9, ] <- 1:2
  expect_true(arr$store$exists('long/c.2999999999.0'))
  expect_equal(arr[3e9, ], 1:2)
})

test_that("long dimension: matrix", {
  arr <- long_array(c(3.1e9, 4), c(1e6, 2))
  x <- matrix(1:16, 4)
  arr[(3e9 - 1):(3e9 + 2), ] <- x
  expect_equal(arr[(3e9 - 1):(3e9 + 2), ], x)
})

test_that("long dimension: reading too much of a matrix is an error", {
  arr <- long_array(c(3.1e9, 4), c(1e6, 2))
  expect_error(arr[, 1], 'Cannot read more than 2147483647 elements')
})

test_that("long dimension: resize across the integer limit and back", {
  arr <- long_array(2e9, 1e6)
  arr[2e9] <- 7L
  arr$resize(high = 1.1e9)
  expect_identical(arr$shape, 3.1e9)
  arr[3.1e9] <- 8L
  expect_equal(arr[2e9], 7L)
  expect_equal(arr[3.1e9], 8L)
  arr$resize(high = -1.1e9)
  expect_identical(arr$shape, 2000000000L)
  expect_equal(arr[2e9], 7L)
})

test_that("long dimension: resize clips the chunk on the new boundary", {
  arr <- long_array(3.1e9, 1e6)
  arr[3e9 + 1:4] <- 1:4
  arr$resize(high = 3e9 + 2 - 3.1e9)
  arr$resize(high = 10)
  expect_equal(arr[3e9 + 1:4], c(1L, 2L, NA, NA))
})

test_that("long dimension: resize at the low end moves the chunks", {
  arr <- long_array(3.1e9, 1e6)
  arr[3e9 + 1:4] <- 1:4
  arr$resize(low = 1e6)
  expect_identical(arr$shape, 3.101e9)
  expect_equal(arr[3.001e9 + 1:4], 1:4)
})

test_that("long dimension: promote() keeps the shape", {
  arr <- long_array(3.1e9, 1e6)
  arr[3e9] <- 7L
  arr$promote(1L)
  expect_identical(arr$shape, c(1, 3.1e9))
  expect_equal(arr[1, 3e9], 7L)
})

test_that("long dimension: shape survives a round-trip through the metadata", {
  fn <- tempfile(fileext = '.zarr')
  on.exit(unlink(fn, recursive = TRUE))
  z <- create_zarr(fn)
  def <- define_array('uint8', 3.1e9)
  while (length(def$codecs) > 1L && 'blosc' %in% def$codec_info$codec) def$remove_codec('blosc')
  def$chunk_shape <- 1e6
  z$add_array('/', 'long', def)
  expect_match(paste(readLines(file.path(fn, 'long', 'zarr.json')), collapse = ''), '3100000000')
  expect_identical(as.numeric(open_zarr(fn)[['/long']]$shape), 3.1e9)
})

test_that("long dimension: shape is printed in full", {
  arr <- long_array(3.1e9, 1e6)
  expect_output(str(arr), '3100000000')
  expect_match(arr$details()['shape'], '3100000000')
})

test_that("last chunk just below the integer limit does not overflow", {
  arr <- long_array(.Machine$integer.max, 1e6)
  arr[2147483643:2147483647] <- 1:5
  expect_equal(arr[2147483643:2147483647], 1:5)
})
