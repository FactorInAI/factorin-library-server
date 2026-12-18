# The stylesheet a test's page links to. The engine's layout links the
# `tailwind` build, which is generated rather than committed, so a page drawn
# before it is built is a missing asset and a 500. tailwindcss-rails hooks its
# build into test:prepare only when that task exists, and it exists only where
# the test_unit railtie is loaded, which this host does not load. So this host
# declares the task itself, and `bin/rails test` runs it before the suite.
desc "Build what the test suite needs: the stylesheet"
task "test:prepare" => "tailwindcss:build"
