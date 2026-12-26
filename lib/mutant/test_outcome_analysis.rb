# frozen_string_literal: true

module Mutant
  # Explicit, bounded collection settings for per-example mutation evidence.
  class TestOutcomeAnalysis
    include Adamantium::Flat, Anima.new(:max_mutations, :max_output_bytes, :max_tests, :max_workers, :max_seconds)

    DEFAULT = new(max_mutations: 100, max_output_bytes: 1_048_576, max_tests: 100, max_workers: 1, max_seconds: 300)
  end
end
