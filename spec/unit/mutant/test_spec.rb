# frozen_string_literal: true

RSpec.describe Mutant::Test do
  let(:expression_a) { parse_expression('Example::One#first') }
  let(:expression_b) { parse_expression('Example::One#second') }

  describe '#initialize' do
    it 'freezes the declared expressions' do
      test = described_class.new(id: 'test-a', expressions: [expression_a])

      expect(test.expressions).to be_frozen
      expect(test.expressions.fetch(0)).to be_frozen
    end
  end

  describe '#expressions' do
    it 'exposes all declared expressions' do
      test = described_class.new(id: 'test-a', expressions: [expression_a, expression_b])

      expect(test.expressions).to eql([expression_a, expression_b])
    end
  end

  describe '#identification' do
    it 'exposes the stable physical test identity' do
      test = described_class.new(id: 'test-a', expressions: [expression_a])

      expect(test.identification).to eql('test-a')
    end
  end

  describe 'equality' do
    it 'considers tests with the same identity and expressions equal' do
      test_a = described_class.new(id: 'test-a', expressions: [expression_a])
      test_b = described_class.new(id: 'test-a', expressions: [expression_a])

      expect(test_a).to eql(test_b)
    end

    it 'considers tests with different expressions different' do
      test_a = described_class.new(id: 'test-a', expressions: [expression_a])
      test_b = described_class.new(id: 'test-a', expressions: [expression_b])

      expect(test_a).not_to eql(test_b)
    end

    it 'considers tests with different identity different' do
      test_a = described_class.new(id: 'test-a', expressions: [expression_a])
      test_b = described_class.new(id: 'test-b', expressions: [expression_a])

      expect(test_a).not_to eql(test_b)
    end
  end
end
