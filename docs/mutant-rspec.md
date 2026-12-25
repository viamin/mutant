mutant-rspec
============

Before starting with mutant its recommended to understand the
[nomenclature](/docs/nomenclature.md).

## Setup

To add mutant to your rspec code base you need to:

1. Add `mutant-rspec` as development dependency to your `Gemfile` or `.gemspec`

   This may look like:

   ```ruby
   # A gemfile
   gem 'mutant-rspec'
   ```

## Opt-in per-example mutation evidence

`--test-outcomes` records bounded, per-example RSpec observations in the normal
results YAML under `test_outcome_analysis`. It is intended for reviewing costly,
overlapping examples; it does not change normal mutation gating unless explicitly
enabled.

```sh
bundle exec mutant run --use rspec --test-outcomes --results-dir .mutant/results 'YourLibrary*'
```

The export is versioned and includes source revision/content-bound mutation IDs,
stable RSpec location/description hashes, selected-test provenance, mutation kind
and expected result, example durations, and observed statuses. RSpec runs the
selected examples without `--fail-fast` in this mode so later examples are still
observed after an assertion kill. Normal runs retain the existing fail-fast
execution path.

Collection is bounded to 100 mutations, 100 selected examples per mutation, one
worker, and five minutes per mutation. Exhausted or aborted work remains in the
export as `timeout`, `not_run_due_to_early_termination`, `process_abort`, or
`infrastructure_error`; missing data is unknown, never a survival result. A
failed neutral control is emitted as `baseline_failure` and invalidates any
redundancy recommendation, as does an empty selection for a requested scope.

Per-example durations include only example execution. Boot, group fixtures and
teardown are shared costs and must not be treated as independently additive.
Equal observed kill sets are evidence for review, not proof of semantic
equivalence or a globally optimal reduction. Review security, concurrency,
tenant/persistence, boundary and integration contracts. Re-run any proposed
reduction against the original suite on the same mutation universe before using
it.

2. Run mutant against the rspec integration

   ```sh
   bundle exec mutant --include lib --require 'your_library.rb' --use rspec -- 'YourLibrary*'
   ```

## Run through example

This uses [mbj/auom](https://github.com/mbj/auom) a small library that
has 100% mutation coverage. Its tests execute very fast and do not have any IO
so its a good playground example to interact with.

All the setup described above is already done.

```sh
git clone https://github.com/mbj/auom
cd auom
bundle install # gemfile references mutant-rspec already
bundle exec mutant --include lib --require auom --use rspec -- 'AUOM*'
```

This prints a report like:

```sh
Mutant configuration:
Matcher:         #<Mutant::Matcher::Config match_expressions: [AUOM*]>
Integration:     Mutant::Integration::Rspec
Jobs:            8
Includes:        ["lib"]
Requires:        ["auom"]
Subjects:        23
Mutations:       1003
Results:         1003
Kills:           1003
Alive:           0
Runtime:         51.52s
Killtime:        200.13s
Overhead:        -74.26%
Mutations/s:     19.47
Coverage:        100.00%
```

Now lets try adding some redundant (or unspecified) code:

```sh
patch -p1 <<'PATCH'
--- a/lib/auom/unit.rb
+++ b/lib/auom/unit.rb
@@ -170,7 +170,7 @@ module AUOM
     # TODO: Move defaults coercions etc to .build method
     #
     def self.new(scalar, numerators = nil, denominators = nil)
-      scalar = rational(scalar)
+      scalar = rational(scalar) if true

       scalar, numerators   = resolve([*numerators], scalar, :*)
       scalar, denominators = resolve([*denominators], scalar, :/)
PATCH
```

Running mutant again prints the following:

```sh
evil:AUOM::Unit.new:/home/mrh-dev/example/auom/lib/auom/unit.rb:172:45e17
@@ -1,9 +1,7 @@
 def self.new(scalar, numerators = nil, denominators = nil)
-  if true
-    scalar = rational(scalar)
-  end
+  scalar = rational(scalar)
   scalar, numerators = resolve([*numerators], scalar, :*)
   scalar, denominators = resolve([*denominators], scalar, :/)
   super(scalar, *[numerators, denominators].map(&:sort)).freeze
 end
-----------------------
Mutant configuration:
Matcher:         #<Mutant::Matcher::Config match_expressions: [AUOM*]>
Integration:     Mutant::Integration::Rspec
Jobs:            8
Includes:        ["lib"]
Requires:        ["auom"]
Subjects:        23
Mutations:       1009
Results:         1009
Kills:           1008
Alive:           1
Runtime:         50.93s
Killtime:        190.09s
Overhead:        -73.21%
Mutations/s:     19.81
Coverage:        99.90%
```

This shows mutant detected the alive mutation. Which shows the conditional we deliberately added above is redundant.

Feel free to also remove some tests. Or do other modifications to either test or code.

Covered Subjects
----------------

By default mutant selects the tests for a subject by the description of their
example group. That is coarse: all examples of a namespace are used to verify
all mutations of that namespace.

An example can declare the subjects it covers. The `cover` matcher does that:

```ruby
RSpec.describe MyApp::Calculator do
  it 'verifies the combined operation' do
    is_expected.to cover('MyApp::Calculator#add')
    is_expected.to cover('MyApp::Calculator#subtract')

    expect(subject.add(1, 2)).to eql(3)
    expect(subject.subtract(3, 1)).to eql(2)
  end
end
```

The example above covers two subjects. This is useful when one expensive
operation is verified by several distinct assertions. Without the multi subject
annotation such an example would either have to be split into two examples
again, or declare the whole `MyApp::Calculator` namespace and thereby select
the example for every mutation of that namespace.

The same can be expressed with metadata:

```ruby
RSpec.describe MyApp::Calculator do
  it 'verifies the combined operation',
     mutant_expression: ['MyApp::Calculator#add', 'MyApp::Calculator#subtract'] do
    expect(subject.add(1, 2)).to eql(3)
    expect(subject.subtract(3, 1)).to eql(2)
  end
end
```

The `mutant_expression` metadata also accepts a single expression and a
constant:

```ruby
it 'verifies the addition', mutant_expression: 'MyApp::Calculator#add' do
  # ...
end

it 'verifies the addition', mutant_expression: MyApp::Calculator do
  # ...
end
```

Selection semantics:

* An example is selected for a subject when any of its declared subjects
  matches the subject.
* A declared subject is never broadened. `MyApp::Calculator#add` stays a
  method expression, it is not turned into the `MyApp::Calculator` namespace.
* Namespace and wildcard expressions keep their meaning. An example that
  declares `MyApp::Calculator` or `MyApp::Calculator*` is selected for every
  mutation of that namespace.
* Subjects without a precisely declared example fall back to the namespace
  wide examples, exactly as before. Such a fallback does not cover the
  subject, a mutation of it stays alive unless an example asserts on it.
* The example is executed once per mutation, even when several of its declared
  subjects match.

Reports list the declared subjects next to the stable identity of the
physical example:

```sh
subject-a
- rspec:0:./spec/unit/spec_helper.rb:12/MyApp::Calculator verifies the combined operation [MyApp::Calculator#add, MyApp::Calculator#subtract]
```

Note that covering multiple subjects does not prove that two examples are
redundant. Consolidating examples is a human decision, mutant does not delete
tests on its own.

Test-Selection
--------------

Mutation testing is slow. The key to making it fast is selecting the correct
set of tests to run.  Mutant currently supports the following built-in
strategy for selecting tests/specs:

Mutant uses the "longest rspec example group descriptions prefix match" to
select the tests to run.

Example for a subject like `Foo::Bar#baz` it will run all example groups with
description prefixes in `Foo::Bar#baz`, `Foo::Bar` and `Foo`. The order is
important, so if mutant finds example groups in the current prefix level,
these example groups *must* kill the mutation.

Rails
-------

To mutation test Rails models with rspec, comment out `require 'rspec/autorun'`
from your `spec_helper.rb` file. Having done so you should be able to use
commands like the following:

```sh
RAILS_ENV=test bundle exec mutant -r ./config/environment --use rspec User
```

Passing in RSpec Options
------------------------

**NOTE: Experimental**

You can control some aspects of RSpec using the `SPEC_OPTS` environment variable as usual. If you want mutant to only pay attention to specs in a certain directory, you can run

```sh
SPEC_OPTS="--pattern spec/subdir_only/**/*_spec.rb" bundle exec mutant --use rspec SomeClass
```
