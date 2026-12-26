# frozen_string_literal: true

module Mutant
  module Result
    class Env
      class IO
        # Serializes the opt-in, bounded per-example mutation outcome export.
        #
        # Explicitly records when the collected mutations are a bounded subset
        # of the full universe, so a reviewer can never mistake a truncated
        # collection run for a complete one.
        class TestOutcomeAnalysis
          include Concord.new(:env_result, :ref)

          class ResultDuration
            include Concord.new(:result)

            def call
              result.outcomes.sum { |outcome| outcome.fetch('duration', 0.0) }
            end
          end
          private_constant :ResultDuration

          COST_MODEL = {
            'process_boot'          => 'unknown',
            'shared_group_fixtures' => 'unknown',
            'per_example'           => 'RSpec execution_result.run_time; may include example-local hooks'
          }.freeze
          private_constant :COST_MODEL

          def call
            analysis = config.test_outcome_analysis

            {
              'format_version'    => 2,
              'provenance'        => provenance,
              'limits'            => analysis.to_h.transform_keys(&:to_s),
              'cost_model'        => cost_model,
              'analysis_complete' => skipped_mutations.zero?,
              'skipped_mutations' => skipped_mutations,
              'mutations'         => serialize_mutations(analysis.max_mutations)
            }
          end

        private

          def config
            env_result.env.config
          end

          def provenance
            {
              'source_revision' => ref,
              'integration'     => config.integration.name,
              'selection'       => 'mutant selector; RSpec location and full description'
            }
          end

          def all_mutation_results
            env_result.subject_results.flat_map(&:mutation_results)
          end

          def cost_model
            COST_MODEL.merge(
              'collection_duration'       => collection_duration,
              'observed_example_duration' => observed_example_duration,
              'overhead_duration'         => collection_duration - observed_example_duration,
              'overhead_derivation'       => 'collection_duration - observed_example_duration'
            )
          end

          def collection_duration
            test_results.sum(&:runtime)
          end

          def observed_example_duration
            test_results.sum { |result| ResultDuration.new(result).call }
          end

          def test_results
            all_mutation_results.filter_map do |mutation_result|
              isolation = mutation_result.isolation_result
              value = isolation.value if isolation.success?
              value if value.instance_of?(Result::Test)
            end
          end

          # Mutations in the full universe that were never attempted because
          # collection is bounded (by count, time, or early termination).
          #
          # @return [Integer]
          def skipped_mutations
            env_result.env.mutations.length - all_mutation_results.length
          end

          def serialize_mutations(max_mutations)
            all_mutation_results.first(max_mutations).map do |mutation_result|
              MutationOutcome.new(mutation_result, subject_tests(mutation_result)).call
            end
          end

          def subject_tests(mutation_result)
            subject_results_by_subject.fetch(mutation_result.mutation.subject).tests
          end

          def subject_results_by_subject
            @subject_results_by_subject ||= env_result.subject_results.to_h { |result| [result.subject, result] }
          end
        end
      end
    end
  end
end
