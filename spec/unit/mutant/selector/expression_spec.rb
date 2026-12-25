# frozen_string_literal: true

RSpec.describe Mutant::Selector::Expression do
  describe '#call' do
    let(:object) { described_class.new(integration) }

    let(:subject_class) do
      parse = method(:parse_expression)

      Class.new(Mutant::Subject) do
        define_method(:expression) do
          parse.('SubjectA')
        end

        define_method(:match_expressions) do
          [expression] << parse.('SubjectB')
        end
      end
    end

    let(:mutation_subject) { subject_class.new(context, node)                                        }
    let(:context)          { instance_double(Mutant::Context)                                        }
    let(:node)             { instance_double(Parser::AST::Node)                                      }
    let(:integration)      { instance_double(Mutant::Integration, all_tests: all_tests)              }
    let(:test_a)           { instance_double(Mutant::Test, expressions: [parse_expression('SubjectA')]) }
    let(:test_b)           { instance_double(Mutant::Test, expressions: [parse_expression('SubjectB')]) }
    let(:test_c)           { instance_double(Mutant::Test, expressions: [parse_expression('SubjectC')]) }
    let(:test_multi) do
      instance_double(
        Mutant::Test,
        expressions: [parse_expression('SubjectA'), parse_expression('SubjectB')]
      )
    end
    let(:test_alias) do
      instance_double(
        Mutant::Test,
        expressions: [parse_expression('SubjectA'), parse_expression('SubjectA')]
      )
    end

    subject { object.call(mutation_subject) }

    context 'without available tests' do
      let(:all_tests) { [] }

      it { should eql([]) }
    end

    context 'without qualifying tests' do
      let(:all_tests) { [test_c] }

      it { should eql([]) }
    end

    context 'with qualifying tests for first match expression' do
      let(:all_tests) { [test_a] }

      it { should eql([test_a]) }
    end

    context 'with qualifying tests for second match expression' do
      let(:all_tests) { [test_b] }

      it { should eql([test_b]) }
    end

    context 'with qualifying tests for the first and second match expression' do
      let(:all_tests) { [test_a, test_b] }

      it { should eql([test_a]) }
    end

    context 'with a test covering multiple expressions' do
      let(:all_tests) { [test_multi] }

      it 'selects the test for the matching declared expression' do
        should eql([test_multi])
      end
    end

    context 'with a test covering multiple expressions and unrelated tests' do
      let(:all_tests) { [test_c, test_multi] }

      it 'selects only the test with a matching declared expression' do
        should eql([test_multi])
      end
    end

    context 'with a test declaring the same expression multiple times' do
      let(:all_tests) { [test_alias] }

      it 'selects the test exactly once' do
        should eql([test_alias])
      end
    end
  end
end
