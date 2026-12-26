# frozen_string_literal: true

module Mutant
  module Result
    class Env
      class IO
        class TestOutcomeAnalysis
          # Serializes a single mutation's observed per-example outcomes.
          #
          # Tests mutant selected for the subject but never ran (dropped by
          # the integration's test budget) are recorded as `not_selected`
          # rather than silently omitted, so their absence can never be
          # misread as a `survived` mutation.
          class MutationOutcome
            include Concord.new(:mutation_result, :subject_tests)

            ASSERTING_STATUSES = %w[passed failed].freeze
            private_constant :ASSERTING_STATUSES

            def call
              mutation = mutation_result.mutation

              {
                'id'                => stable_mutation_id(mutation),
                'kind'              => mutation.class::SYMBOL,
                'expected_outcome'  => mutation.class::TEST_PASS_SUCCESS ? 'pass' : 'failure',
                'subject'           => mutation.subject.identification,
                'source_digest'       => Digest::SHA256.hexdigest(mutation.source),
                'collection_duration' => result&.runtime,
                'output_truncated'    => result&.output_truncated || false,
                'selected_tests'      => result ? result.tests.map(&:id) : EMPTY_ARRAY,
                'outcomes'          => outcomes(mutation),
                'collection_status' => collection_status
              }
            end

          private

            def result
              isolation = mutation_result.isolation_result
              return unless isolation.success?

              value = isolation.value
              value if value.instance_of?(Result::Test)
            end

            def stable_mutation_id(mutation)
              Digest::SHA256.hexdigest([mutation.identification, mutation.subject.source, mutation.source].join("\0"))
            end

            def outcomes(mutation)
              return EMPTY_ARRAY unless result

              serialize_outcomes(mutation) + not_selected_outcomes
            end

            def serialize_outcomes(mutation)
              result.outcomes.map do |outcome|
                outcome.merge('status' => outcome_status(mutation, outcome.fetch('status')))
              end
            end

            def outcome_status(mutation, status)
              return status unless ASSERTING_STATUSES.include?(status)

              if mutation.class::TEST_PASS_SUCCESS
                status.eql?('passed') ? 'baseline_pass' : 'baseline_failure'
              else
                status.eql?('failed') ? 'assertion_kill' : 'survived'
              end
            end

            def not_selected_outcomes
              dropped_tests.map { |test| { 'status' => 'not_selected', 'test_id' => test.id } }
            end

            def dropped_tests
              executed_ids = result.tests.to_h { |test| [test.id, true] }
              subject_tests.reject { |test| executed_ids.key?(test.id) }
            end

            def collection_status
              return isolation_status unless result
              return 'invalid_zero_selected_examples' if result.tests.empty?
              return 'partially_observed' if dropped_tests.any?
              return 'not_fully_observed' unless fully_observed?

              'complete'
            end

            def fully_observed?
              result.outcomes.all? { |outcome| ASSERTING_STATUSES.include?(outcome.fetch('status')) }
            end

            def isolation_status
              isolation = mutation_result.isolation_result
              return 'process_abort' if isolation.is_a?(Isolation::Fork::ChildError)

              'infrastructure_error'
            end
          end
        end
      end
    end
  end
end
