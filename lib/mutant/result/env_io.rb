# frozen_string_literal: true

module Mutant
  module Result
    class Env
      class IO
        include Concord.new(:env_result)

        def call
          ref = git_ref
          ts  = Time.now.utc
          dir = config.results_dir
          dir.mkpath
          dir.join("#{ts.strftime('%Y%m%dT%H%M%SZ')}-#{ref[0, 7]}.yml")
             .write(YAML.dump(build_hash(ref, ts)))
        end

      private

        def classify_mutations
          mutation_results = all_mutation_results
          killed, rest = mutation_results.partition(&:success?)
          alive, errored = rest.partition { |result| result.isolation_result.success? }
          [killed, alive, errored]
        end

        def build_hash(ref, ts)
          killed, alive, errored = classify_mutations

          {
            'format_version'    => 2,
            'ran_at'            => ts,
            'git_ref'           => ref,
            'since'             => config.since_revision,
            'total_mutations'   => killed.length + alive.length + errored.length,
            'killed'            => killed.length,
            'alive'             => alive.length,
            'errored'           => errored.length,
            'alive_mutations'   => alive.map(&method(:serialize_alive)),
            'errored_mutations' => errored.map(&method(:serialize_errored))
          }.tap do |result|
            result['test_outcome_analysis'] = serialize_test_outcome_analysis(ref) if config.test_outcome_analysis?
          end
        end

        def config
          env_result.env.config
        end

        def git_ref
          stdout, status = config.open3.capture2('git', 'rev-parse', 'HEAD', binmode: true)
          return stdout.strip if status.success?

          'unknown'
        end

        def all_mutation_results
          env_result.subject_results.flat_map(&:mutation_results)
        end

        def serialize_alive(mutation_result)
          mutation = mutation_result.mutation
          subject  = mutation.subject
          diff     = Diff.build(subject.source, mutation.source)

          {
            'subject'       => subject.identification,
            'subject_path'  => subject.source_path.to_s,
            'source_line'   => subject.source_line,
            'mutation_diff' => diff.diff || ''
          }
        end

        def serialize_errored(mutation_result)
          isolation = mutation_result.isolation_result
          {
            'subject' => mutation_result.mutation.subject.identification,
            'error'   => isolation_error(isolation)
          }
        end

        def serialize_test_outcome_analysis(ref)
          analysis = config.test_outcome_analysis

          {
            'format_version' => 1,
            'provenance'     => {
              'source_revision' => ref,
              'integration'     => config.integration.name,
              'selection'       => 'mutant selector; RSpec location and full description'
            },
            'limits'         => analysis.to_h.transform_keys(&:to_s),
            'cost_model'     => {
              'process_boot'          => 'unknown',
              'shared_group_fixtures' => 'unknown',
              'per_example'           => 'RSpec execution_result.run_time; may include example-local hooks'
            },
            'mutations'      => all_mutation_results.first(analysis.max_mutations).map(&method(:serialize_outcome_mutation))
          }
        end

        def serialize_outcome_mutation(mutation_result)
          mutation = mutation_result.mutation
          result = test_result(mutation_result)

          {
            'id'                => stable_mutation_id(mutation),
            'kind'              => mutation.class::SYMBOL,
            'expected_outcome'  => mutation.class::TEST_PASS_SUCCESS ? 'pass' : 'failure',
            'subject'           => mutation.subject.identification,
            'source_digest'     => Digest::SHA256.hexdigest(mutation.source),
            'selected_tests'    => result ? result.tests.map(&:id) : EMPTY_ARRAY,
            'outcomes'          => result ? serialize_outcomes(mutation, result.outcomes) : EMPTY_ARRAY,
            'collection_status' => collection_status(result, mutation_result.isolation_result)
          }
        end

        def stable_mutation_id(mutation)
          Digest::SHA256.hexdigest([mutation.identification, mutation.subject.source, mutation.source].join("\0"))
        end

        def test_result(mutation_result)
          isolation = mutation_result.isolation_result
          return unless isolation.success?

          value = isolation.value
          value if value.instance_of?(Result::Test)
        end

        def collection_status(result, isolation)
          return isolation_status(isolation) unless result
          return 'invalid_zero_selected_examples' if result.tests.empty?

          'complete_or_partial'
        end

        def serialize_outcomes(mutation, outcomes)
          outcomes.map { |outcome| outcome.merge('status' => outcome_status(mutation, outcome.fetch('status'))) }
        end

        def outcome_status(mutation, status)
          return status unless %w[passed failed].include?(status)

          if mutation.class::TEST_PASS_SUCCESS
            status.eql?('passed') ? 'baseline_pass' : 'baseline_failure'
          else
            status.eql?('failed') ? 'assertion_kill' : 'survived'
          end
        end

        def isolation_status(isolation)
          return 'process_abort' if isolation.is_a?(Isolation::Fork::ChildError)

          'infrastructure_error'
        end

        def isolation_error(isolation)
          if isolation.is_a?(Isolation::Fork::ForkError)
            isolation.class.name
          else
            format_error(isolation.value)
          end
        end

        def format_error(exception)
          case exception
          when Isolation::Result::SerializedException
            "#{exception.exception_class_name}: #{exception.inspection}"
          else
            exception.inspect
          end
        end

      end
    end
  end
end
