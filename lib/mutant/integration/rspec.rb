# frozen_string_literal: true

require "parser/ruby#{RUBY_VERSION[/\A\d+\.\d+/].delete('.')}"
require 'rspec/core'

module Mutant
  class Integration
    # Rspec integration
    class Rspec < self

      EXIT_SUCCESS         = 0
      CLI_OPTIONS          = IceNine.deep_freeze(%w[spec --fail-fast])
      ANALYSIS_CLI_OPTIONS = IceNine.deep_freeze(%w[spec])

      private_constant(*constants(false))

      # Test if integration supports bounded per-example test outcome analysis
      #
      # @return [Boolean]
      def self.supports_test_outcome_analysis?
        true
      end

      class State
        define_method(:initialize) do |examples:, formatter:, output:, runner:|
          @examples = examples
          @formatter = formatter
          @output   = output
          @runner   = runner
        end

        attr_reader :examples, :formatter, :output, :runner
      end
      private_constant :State

      define_method(:initialize) do |*arguments|
        super(*arguments)
        @state = State.new(
          examples:  RspecSupport::Examples.build(expression_parser: expression_parser, world: RSpec.world),
          formatter: RspecSupport::OutcomeFormatter.new,
          output:    build_output,
          runner:    RSpec::Core::Runner.new(RSpec::Core::ConfigurationOptions.new(cli_options))
        )
      end

      def setup
        RSpec::Matchers.prepend(RspecSupport::Matchers)
        RSpec.configuration.add_formatter(formatter) if test_outcome_analysis?
        runner.setup($stderr, output)
        self
      end
      memoize :setup

      def call(tests)
        selected_tests = selected_tests(tests)
        filter(selected_tests)

        build_result(selected_tests, tests)
      end

      def all_tests
        examples.all_tests
      end
      memoize :all_tests

    private

      def selected_tests(tests)
        test_outcome_analysis? ? tests.first(max_tests) : tests
      end

      def filter(tests)
        examples.filter(tests.map(&examples.method(:fetch)))
      end

      def build_result(selected_tests, tests)
        start = Timer.now
        passed = run_specs.equal?(EXIT_SUCCESS)
        output.rewind

        Result::Test.new(
          output:           output.read,
          output_truncated: output_truncated?,
          outcomes:         outcomes(selected_tests),
          passed:           passed,
          runtime:          Timer.now - start,
          tests:            test_outcome_analysis? ? selected_tests : tests
        )
      end

      def output
        state.output
      end

      def output_truncated? = test_outcome_analysis? && output.truncated?

      def formatter
        state.formatter
      end

      def cli_options
        test_outcome_analysis? ? ANALYSIS_CLI_OPTIONS : CLI_OPTIONS
      end

      def max_tests
        return Float::INFINITY unless test_outcome_analysis?

        config.test_outcome_analysis.max_tests
      end

      def max_output_bytes
        config.test_outcome_analysis.max_output_bytes
      end

      def build_output
        return StringIO.new unless test_outcome_analysis?

        RspecSupport::LimitedOutput.new(max_output_bytes)
      end

      def outcomes(selected_tests)
        return EMPTY_ARRAY unless test_outcome_analysis?

        formatter.outcomes(selected_tests.map { |test| [examples.fetch(test), test] }.to_h)
      end

      def test_outcome_analysis?
        config.test_outcome_analysis?
      end

      def runner
        state.runner
      end

      def examples
        state.examples
      end

      def run_specs
        return runner.run_specs(examples.ordered_groups) unless test_outcome_analysis?

        Timeout.timeout(config.test_outcome_analysis.max_seconds) { runner.run_specs(examples.ordered_groups) }
      rescue SystemExit => exception
        exception.status
      rescue Timeout::Error
        formatter.timeout!
        1
      end

      attr_reader :state

    end # Rspec

    module RspecSupport
      DEFAULT_EXPRESSION = Expression::Namespace::Recursive.new(scope_name: nil)
      DESCRIPTION_CANDIDATE = /\A(?<expression>[^ ]+)(?: )?/.freeze
      EXAMPLE_METHODS     = IceNine.deep_freeze(%i[example it scenario specify])
      EXPECTATION_METHODS = IceNine.deep_freeze(%i[not_to to to_not])
      TEST_ID_FORMAT      = 'rspec:%<digest>s:%<location>s/%<description>s'

      def self.cover_annotation?(expected)
        case expected
        when Module
          !expected.name.nil?
        when String
          Config::DEFAULT.expression_parser.try_parse(expected)
        else
          false
        end
      end

      module Matchers
        private

        def cover(expected)
          if RspecSupport.cover_annotation?(expected)
            CoverMatcher.new(expected)
          else
            super
          end
        end
      end

      class CoverMatcher
        include Concord.new(:expected)

        def matches?(*)
          true
        end

        def description
          "cover #{expected.inspect}"
        end

        def failure_message
          description
        end

        def failure_message_when_negated
          description
        end
      end

      class Examples
        include Concord.new(:resolver, :world)

        def self.build(expression_parser:, world:)
          new(ExpressionResolver.build(expression_parser), world)
        end

        def all_tests
          index.keys
        end

        def fetch(test)
          index.fetch(test)
        end

        def filter(selected_examples)
          world.filtered_examples.each_value do |examples|
            examples.keep_if(&selected_examples.method(:include?))
          end
        end

        def ordered_groups
          world.ordered_example_groups
        end

      private

        def available_examples
          world
            .example_groups
            .flat_map { |example_group| [example_group, *example_group.descendants] }
            .flat_map(&:examples)
            .select { |example| example.metadata.fetch(:mutant, true) }
        end

        def index
          @index ||= available_examples.each_with_object({}) do |example, tests|
            tests[parse_test(example)] = example
          end
        end

        def parse_test(example)
          metadata    = example.metadata
          location    = metadata.fetch(:location)
          description = metadata.fetch(:full_description)

          Test.new(
            expressions: resolver.(metadata),
            id:         TEST_ID_FORMAT % {
              digest:      Digest::SHA256.hexdigest([location, description].join("\0")),
              location:    location,
              description: description
            }
          )
        end
      end

      # Records RSpec notifications without changing how RSpec runs examples.
      class OutcomeFormatter
        RSpec::Core::Formatters.register(self, :example_failed, :example_passed, :example_pending)

        def initialize(*)
          @events = {}
          @incomplete_status = 'not_run_due_to_early_termination'
        end

        def example_failed(notification) = record(notification.example, failure_status(notification.example))
        def example_passed(notification) = record(notification.example, 'passed')
        def example_pending(notification) = record(notification.example, 'pending')

        def outcomes(index)
          index.map do |example, test|
            @events.fetch(example) { { 'status' => @incomplete_status } }
              .merge('test_id' => test.id)
          end
        end

        def timeout!
          @incomplete_status = 'timeout'
        end

      private

        def record(example, status)
          @events[example] = {
            'duration' => example.execution_result.run_time,
            'group'    => example.example_group.metadata.fetch(:full_description),
            'status'   => status
          }
        end

        def failure_status(example)
          exception = example.execution_result.exception

          return 'timeout' if exception.is_a?(Timeout::Error) || exception.is_a?(Timeout::ExitException)
          return 'failed' if exception.is_a?(RSpec::Expectations::ExpectationNotMetError)

          'infrastructure_error'
        end
      end

      # Captures formatter output without allowing failing examples to grow the
      # per-mutation result beyond the configured analysis budget.
      class LimitedOutput < StringIO
        attr_reader :truncated

        def initialize(limit)
          super()
          @limit     = limit
          @truncated = false
        end

        def truncated? = truncated

        def write(string)
          if remaining.zero?
            @truncated ||= !string.empty?
            return string.bytesize
          end

          @truncated ||= string.bytesize > remaining
          super(string.byteslice(0, remaining))
          string.bytesize
        end

      private

        def remaining
          @limit - size
        end
      end

      class ExpressionResolver
        include Concord.new(:annotation_parser, :expression_parser, :source_index)

        def self.build(expression_parser)
          new(
            AnnotationParser.new(expression_parser),
            expression_parser,
            SourceIndex.new(ExpressionParser.new(expression_parser))
          )
        end

        # Expressions declared by an example
        #
        # @param [Hash] metadata
        #
        # @return [Array<Expression>]
        def call(metadata)
          resolve(metadata).uniq
        end

      private

        def resolve(metadata)
          return annotation_parser.call(metadata.fetch(:mutant_expression)) if metadata.key?(:mutant_expression)

          source_expressions(metadata) || description_expressions(metadata) || [DEFAULT_EXPRESSION]
        end

        def description_expressions(metadata)
          expression = description_expression(metadata)

          expression && [expression]
        end

        def description_expression(metadata)
          match = DESCRIPTION_CANDIDATE.match(metadata.fetch(:full_description))
          return unless match

          expression_parser.try_parse(match[:expression])
        end

        def source_expressions(metadata)
          expressions = source_index.expressions(metadata)
          return if expressions.empty?

          expressions
        end
      end

      class AnnotationParser
        include Concord.new(:expression_parser)

        # Expressions for annotation
        #
        # @param [String, Module, Array<String, Module>] annotation
        #
        # @return [Array<Expression>]
        def call(annotation)
          case annotation
          when Array
            parse_all(annotation)
          else
            [parse(annotation)]
          end
        end

      private

        def parse_all(annotations)
          fail ArgumentError, 'Empty RSpec mutant annotation' if annotations.empty?

          annotations.map(&method(:parse))
        end

        def parse(annotation)
          expression_parser.(target(annotation))
        end

        def target(element)
          case element
          when Module
            return element.name if element.name

            fail ArgumentError, 'Unsupported anonymous module/class mutant annotation'
          when String
            element
          else
            fail ArgumentError, "Unsupported RSpec mutant annotation: #{element.inspect}"
          end
        end
      end

      module Node
        def self.cover_argument(node)
          return unless node.type.equal?(:send)

          _receiver, method_name, matcher = *node
          return unless EXPECTATION_METHODS.include?(method_name)
          return unless cover_matcher?(matcher)

          matcher.children.fetch(2)
        end

        def self.cover_arguments(node)
          return EMPTY_ARRAY unless node.is_a?(::Parser::AST::Node)

          each(node).filter_map { |child| cover_argument(child) }
        end

        def self.each(node, &block)
          return enum_for(__method__, node) unless block

          yield node

          node.children.grep(::Parser::AST::Node) do |child|
            each(child, &block)
          end
        end

        def self.example_block?(node)
          return false unless node.type.equal?(:block)

          send_node = node.children.fetch(0)

          send_node.type.equal?(:send) && EXAMPLE_METHODS.include?(send_node.children.fetch(1))
        end

        def self.cover_matcher?(matcher)
          matcher.is_a?(::Parser::AST::Node) &&
            matcher.type.equal?(:send) &&
            matcher.children.fetch(0).nil? &&
            matcher.children.fetch(1).equal?(:cover)
        end
      end

      module Source
        def self.path(metadata)
          metadata.fetch(:absolute_file_path) do
            metadata.fetch(:file_path, nil)
          end
        end
      end

      class SourceIndex
        EMPTY_MAP = {}.freeze

        define_method(:initialize) do |parser|
          @cache  = {}
          @parser = parser
        end

        def expressions(metadata)
          path = Source.path(metadata)
          return EMPTY_ARRAY unless path && File.file?(path)

          indexed_expressions(path).fetch(metadata.fetch(:line_number), EMPTY_ARRAY).map do |argument|
            parser.(argument, metadata.fetch(:described_class, nil))
          end
        end

      private

        def indexed_expressions(path)
          cache.fetch(path) { cache[path] = index(path) }
        end

        attr_reader :cache, :parser

        def index(path)
          root = parse(path)
          return EMPTY_MAP unless root

          Node.each(root).with_object(Hash.new { |hash, key| hash[key] = [] }) do |node, indexed_nodes|
            next unless Node.example_block?(node)

            indexed_nodes[node.loc.expression.line].concat(Node.cover_arguments(node.children[2]))
          end
        end

        def parse(path)
          Unparser.parser.parse_with_comments(buffer(path)).first
        rescue ::StandardError
          nil
        end

        def buffer(path)
          ::Parser::Source::Buffer.new(path, source: File.read(path))
        end
      end

      class ExpressionParser
        include Concord.new(:expression_parser)

        def call(node, described_class)
          case node.type
          when :const
            expression_parser.(const_name(node))
          when :send
            parse_send(node, described_class)
          when :str
            value, = node.children

            expression_parser.(value)
          else
            fail(
              ArgumentError,
              "Cannot derive mutant expression from RSpec cover matcher node type #{node.type.inspect}"
            )
          end
        end

      private

        def const_name(node)
          parent, name = *node
          parent = parent_name(parent)

          return name.to_s unless parent

          "#{parent}::#{name}"
        end

        def parent_name(node)
          return unless node
          return if node.type.equal?(:cbase)
          return const_name(node) if node.type.equal?(:const)

          fail ArgumentError, "Cannot derive mutant expression from constant parent node type #{node.type.inspect}"
        end

        def parse_send(node, described_class)
          receiver, method_name, = *node
          return parse_described_class(described_class) if receiver.nil? && method_name.equal?(:described_class)

          fail ArgumentError, "Cannot derive mutant expression from RSpec cover matcher send #{method_name.inspect}"
        end

        def parse_described_class(described_class)
          return expression_parser.(described_class.name) if described_class.is_a?(Module) && described_class.name

          fail ArgumentError, 'Cannot derive mutant expression from anonymous or missing described_class'
        end
      end
    end

  end # Integration
end # Mutant
