# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'

RSpec.describe 'rspec multi subject integration', mutant: false do
  def fixture_library
    <<~'RUBY'
      # frozen_string_literal: true

      module ConsolidatedFixture
        class Calculator
          def first
            1
          end

          def second
            2
          end

          def unrelated
            3
          end
        end
      end

      module UnrelatedFixture
        class Calculator
          def unrelated
            4
          end
        end
      end
    RUBY
  end

  def fixture_specification
    <<~'RUBY'
      # frozen_string_literal: true

      def log_execution(label)
        File.open(File.expand_path('../executions.log', __dir__), 'a') do |file|
          file.puts("#{label} #{ENV.fetch('MUTANT_CURRENT_SUBJECT')}")
        end
      end

      RSpec.describe ConsolidatedFixture::Calculator do
        it('consolidates first and second') do
          is_expected.to cover('ConsolidatedFixture::Calculator#first')
          is_expected.to cover('ConsolidatedFixture::Calculator#second')

          log_execution('consolidated')

          calculator = ConsolidatedFixture::Calculator.new

          expect(calculator.first).to eql(1)
          expect(calculator.second).to eql(2)
        end

        it('declares the same subject twice') do
          is_expected.to cover('ConsolidatedFixture::Calculator#first')
          is_expected.to cover('ConsolidatedFixture::Calculator#first')

          log_execution('overlapping')

          expect(ConsolidatedFixture::Calculator.new.first).to eql(1)
        end
      end
    RUBY
  end

  def verification_script
    <<~'RUBY'
      # frozen_string_literal: true

      require 'json'
      require 'mutant'
      require 'mutant/integration/rspec'

      require_relative 'lib/consolidated_fixture'

      FIXTURE_ROOT = File.expand_path(__dir__)
      EXECUTION_LOG = File.join(FIXTURE_ROOT, 'executions.log')

      Dir.chdir(FIXTURE_ROOT)

      expression_parser = Mutant::Config::DEFAULT.expression_parser

      config = Mutant::Config::DEFAULT.with(
        includes:    [File.join(FIXTURE_ROOT, 'lib')],
        requires:    [File.join(FIXTURE_ROOT, 'lib', 'consolidated_fixture')],
        integration: Mutant::Integration::Rspec,
        matcher:     Mutant::Matcher::Config.new(
          ignore_expressions: [],
          match_expressions:  [
            expression_parser.('ConsolidatedFixture*'),
            expression_parser.('UnrelatedFixture*')
          ],
          subject_filters:    []
        ),
        reporter:    Mutant::Reporter::Null.new
      )

      env = Mutant::Env::Bootstrap.(config)

      selections = env.selections.each_with_object({}) do |(subject, tests), aggregate|
        aggregate[subject.expression.syntax] = tests.map do |test|
          { 'id' => test.id, 'expressions' => test.expressions.map(&:syntax) }
        end
      end

      kills = env.subjects.flat_map do |subject|
        subject.mutations.reject { |mutation| mutation.instance_of?(Mutant::Mutation::Neutral) }.map do |mutation|
          ENV['MUTANT_CURRENT_SUBJECT'] = subject.expression.syntax

          {
            'subject'  => subject.expression.syntax,
            'mutation' => mutation.identification,
            'killed'   => env.kill(mutation).success?
          }
        end
      end

      executions = File.exist?(EXECUTION_LOG) ? File.readlines(EXECUTION_LOG).map(&:chomp) : []

      puts JSON.generate(
        'selections' => selections,
        'kills'      => kills,
        'executions' => executions
      )
    RUBY
  end

  def gemfile_path
    Pathname.new(__dir__).join('../../../Gemfile').expand_path
  end

  let(:selections) { report.fetch('selections') }

  let(:kills) { report.fetch('kills') }

  let(:executions) { report.fetch('executions') }

  def kills_for(subject)
    kills.select { |kill| kill.fetch('subject') == subject }
  end

  def selection_for(subject)
    selections.fetch(subject)
  end

  def executions_for(label, subject)
    executions.count("#{label} #{subject}")
  end

  before(:context) do
    fixture_root = Pathname.new(Dir.mktmpdir('mutant-multi-subject'))

    fixture_root.join('lib').mkpath
    fixture_root.join('spec').mkpath
    fixture_root.join('lib', 'consolidated_fixture.rb').write(fixture_library)
    fixture_root.join('spec', 'consolidated_fixture_spec.rb').write(fixture_specification)
    fixture_root.join('verify.rb').write(verification_script)

    stdout, stderr, status = Open3.capture3(
      { 'BUNDLE_GEMFILE' => gemfile_path.to_s, 'CI' => '1' },
      RbConfig.ruby, fixture_root.join('verify.rb').to_s,
      chdir: fixture_root.to_s
    )

    raise "verification script failed:\n#{stdout}\n#{stderr}" unless status.success?

    @report = JSON.parse(stdout)
  ensure
    fixture_root&.rmtree
  end

  let(:report) { @report }

  it 'declares the precise subjects of a consolidated example' do
    expect(selection_for('ConsolidatedFixture::Calculator#first')).to include(
      hash_including(
        'expressions' => [
          'ConsolidatedFixture::Calculator#first',
          'ConsolidatedFixture::Calculator#second'
        ]
      )
    )
  end

  it 'selects the consolidated example for each declared subject' do
    expect(selection_for('ConsolidatedFixture::Calculator#first')).to include(
      hash_including(
        'expressions' => [
          'ConsolidatedFixture::Calculator#first',
          'ConsolidatedFixture::Calculator#second'
        ]
      )
    )

    expect(selection_for('ConsolidatedFixture::Calculator#second')).to include(
      hash_including(
        'expressions' => [
          'ConsolidatedFixture::Calculator#first',
          'ConsolidatedFixture::Calculator#second'
        ]
      )
    )
  end

  it 'does not broaden the declared subjects to the class namespace' do
    declared = selection_for('ConsolidatedFixture::Calculator#first')
      .flat_map { |test| test.fetch('expressions') }

    expect(declared).not_to include('ConsolidatedFixture::Calculator')
    expect(declared).not_to include('ConsolidatedFixture::Calculator*')
  end

  it 'selects each physical example exactly once' do
    identifiers = selection_for('ConsolidatedFixture::Calculator#first').map { |test| test.fetch('id') }

    expect(identifiers.length).to eql(2)
    expect(identifiers.uniq.length).to eql(2)
  end

  it 'does not select the consolidated example for an unrelated subject' do
    expect(selection_for('UnrelatedFixture::Calculator#unrelated')).to eql([])
  end

  it 'detects mutations of both declared subjects' do
    expect(kills_for('ConsolidatedFixture::Calculator#first')).to all(include('killed' => true))
    expect(kills_for('ConsolidatedFixture::Calculator#second')).to all(include('killed' => true))
  end

  it 'does not detect mutations of unrelated subjects' do
    expect(kills_for('ConsolidatedFixture::Calculator#unrelated')).to all(include('killed' => false))
    expect(kills_for('UnrelatedFixture::Calculator#unrelated')).to all(include('killed' => false))
  end

  it 'executes the consolidated example exactly once per mutation' do
    %w[
      ConsolidatedFixture::Calculator#first
      ConsolidatedFixture::Calculator#second
      ConsolidatedFixture::Calculator#unrelated
    ].each do |subject|
      expect(executions_for('consolidated', subject)).to eql(kills_for(subject).length)
    end
  end

  it 'executes an example with overlapping declarations exactly once per mutation' do
    subject = 'ConsolidatedFixture::Calculator#unrelated'

    expect(executions_for('overlapping', subject)).to eql(kills_for(subject).length)
  end

  it 'does not execute any example for an unrelated subject' do
    subject = 'UnrelatedFixture::Calculator#unrelated'

    expect(executions_for('consolidated', subject)).to eql(0)
    expect(executions_for('overlapping', subject)).to eql(0)
  end
end
