# frozen_string_literal: true

RSpec.describe Mutant::Result::Env::IO::TestOutcomeAnalysis::MutationOutcome do
  subject(:serialized) { described_class.new(mutation_result, subject_tests).call }

  let(:subject_model) { Struct.new(:identification, :source).new('Example#call', 'def call; 1; end') }
  let(:mutation_class) do
    klass = Class.new do
      attr_accessor :identification, :source, :subject
    end
    klass.const_set(:SYMBOL, :evil)
    klass.const_set(:TEST_PASS_SUCCESS, false)
    klass
  end
  let(:mutation) do
    mutation_class.new.tap do |value|
      value.identification = 'evil:example'
      value.source         = 'def call; 2; end'
      value.subject        = subject_model
    end
  end
  let(:test_a) { Mutant::Test.new(expressions: [parse_expression('*')], id: 'rspec:a') }
  let(:test_b) { Mutant::Test.new(expressions: [parse_expression('*')], id: 'rspec:b') }
  let(:subject_tests) { [test_a, test_b] }
  let(:outcomes) { [{ 'status' => 'failed', 'test_id' => test_a.id }] }
  let(:test_result) do
    Mutant::Result::Test.new(
      output:   '',
      output_truncated: false,
      outcomes: outcomes,
      passed:   false,
      runtime:  0.1,
      tests:    executed_tests
    )
  end
  let(:executed_tests) { [test_a] }
  let(:isolation_result) { instance_double(Mutant::Isolation::Result::Success, success?: true, value: test_result) }
  let(:mutation_result) do
    instance_double(Mutant::Result::Mutation, mutation: mutation, isolation_result: isolation_result)
  end

  it 'keeps budget-dropped tests as not selected evidence' do
    expect(serialized).to include(
      'collection_status' => 'partially_observed',
      'outcomes'          => [
        { 'status' => 'assertion_kill', 'test_id' => test_a.id },
        { 'status' => 'not_selected', 'test_id' => test_b.id }
      ]
    )
  end

  context 'with truncated formatter output' do
    let(:test_result) do
      super().with(output_truncated: true)
    end

    it 'records the bounded output as incomplete evidence' do
      expect(serialized).to include('output_truncated' => true)
    end
  end

  context 'with a pending example' do
    let(:outcomes) { [{ 'status' => 'pending', 'test_id' => test_a.id }] }
    let(:executed_tests) { [test_a] }
    let(:subject_tests) { [test_a] }

    it 'keeps the normal RSpec status distinct from infrastructure failure' do
      expect(serialized).to include(
        'collection_status' => 'not_fully_observed',
        'outcomes'          => [{ 'status' => 'pending', 'test_id' => test_a.id }]
      )
    end
  end
end

RSpec.describe Mutant::Result::Env::IO::TestOutcomeAnalysis do
  subject(:serialized) { described_class.new(env_result, 'abc123').call }

  let(:analysis) do
    Mutant::TestOutcomeAnalysis.new(
      max_mutations: 1, max_output_bytes: 100, max_tests: 2, max_workers: 1, max_seconds: 1
    )
  end
  let(:config) { instance_double(Mutant::Config, integration: double(name: 'rspec'), test_outcome_analysis: analysis) }
  let(:env) { instance_double(Mutant::Env, config: config, mutations: [mutation, Object.new]) }
  let(:subject_model) { Struct.new(:identification, :source).new('Example#call', 'def call; 1; end') }
  let(:mutation_class) do
    klass = Class.new do
      attr_accessor :identification, :source, :subject
    end
    klass.const_set(:SYMBOL, :evil)
    klass.const_set(:TEST_PASS_SUCCESS, false)
    klass
  end
  let(:mutation) do
    mutation_class.new.tap do |value|
      value.identification = 'evil:example'
      value.source         = 'def call; 2; end'
      value.subject        = subject_model
    end
  end
  let(:test) { Mutant::Test.new(expressions: [parse_expression('*')], id: 'rspec:a') }
  let(:test_result) do
    Mutant::Result::Test.new(
      output:   '',
      output_truncated: false,
      outcomes: [{ 'duration' => 0.05, 'status' => 'failed', 'test_id' => test.id }],
      passed:   false,
      runtime:  0.1,
      tests:    [test]
    )
  end
  let(:isolation_result) { instance_double(Mutant::Isolation::Result::Success, success?: true, value: test_result) }
  let(:mutation_result) do
    instance_double(Mutant::Result::Mutation, mutation: mutation, isolation_result: isolation_result)
  end
  let(:subject_result) do
    instance_double(Mutant::Result::Subject, subject: subject_model, mutation_results: [mutation_result], tests: [test])
  end
  let(:env_result) { instance_double(Mutant::Result::Env, env: env, subject_results: [subject_result]) }

  it 'exports collection duration and the derivation of unallocated overhead' do
    expect(serialized).to include(
      'format_version'    => 2,
      'analysis_complete' => false,
      'skipped_mutations' => 1
    )
    expect(serialized.fetch('cost_model')).to include(
      'collection_duration'       => 0.1,
      'observed_example_duration' => 0.05,
      'overhead_duration'         => 0.05,
      'overhead_derivation'       => 'collection_duration - observed_example_duration'
    )
    expect(serialized.fetch('mutations').first).to include('collection_duration' => 0.1)
  end
end
