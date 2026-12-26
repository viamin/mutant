# frozen_string_literal: true

module Mutant
  # Standalone configuration of a mutant execution.
  #
  # Does not reference any "external" volatile state. The configuration applied
  # to current environment is being represented by the Mutant::Env object.
  class Config
    include Adamantium::Flat, Anima.new(
      :condition_variable,
      :coverage_criteria,
      :environment_variables,
      :expression_parser,
      :fail_fast,
      :includes,
      :integration,
      :isolation,
      :jobs,
      :kernel,
      :load_path,
      :matcher,
      :mutex,
      :open3,
      :pathname,
      :reporter,
      :requires,
      :results_dir,
      :since_revision,
      :test_outcome_analysis,
      :thread,
      :zombie
    )

    %i[fail_fast zombie].each do |name|
      define_method(:"#{name}?") { public_send(name) }
    end

    def test_outcome_analysis?
      !test_outcome_analysis.nil?
    end

  end # Config
end # Mutant
