# frozen_string_literal: true

RSpec.describe Mutant::Matcher::Filter::Method, mutant_expression: 'Mutant::Matcher::Filter::Method*' do
  let(:object)     { described_class.new(matcher, expression) }
  let(:matcher)    { instance_double(Mutant::Matcher)         }
  let(:expression) { parse_expression('TestApp::Literal#string') }
  let(:env)        { instance_double(Mutant::Env::Bootstrap) }

  describe '#call' do
    subject { object.call(env) }

    context 'with a matching subject' do
      let(:matching_subject) do
        instance_double(Mutant::Subject, expression: parse_expression(expression.syntax))
      end

      let(:other_subject) do
        instance_double(Mutant::Subject, expression: parse_expression('TestApp::Literal#symbol'))
      end

      before do
        expect(matcher).to receive(:call).with(env).and_return([matching_subject, other_subject])
      end

      it 'returns only the exact expression subject' do
        should eql([matching_subject])
      end
    end

    context 'without a matching subject' do
      let(:other_subject) do
        instance_double(Mutant::Subject, expression: parse_expression('TestApp::Literal#symbol'))
      end

      before do
        expect(matcher).to receive(:call).with(env).and_return([other_subject])
        expect(env).to receive(:warn).with('TestApp::Literal#string could not produce a subject')
      end

      it 'warns and returns no subjects' do
        should eql([])
      end
    end
  end
end
