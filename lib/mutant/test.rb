# frozen_string_literal: true

module Mutant
  # Abstract base class for test that might kill a mutation
  class Test
    include Adamantium::Flat, Anima.new(
      :expressions,
      :id
    )

    # Initialize object
    #
    # @param [Hash] attributes
    #
    # @return [undefined]
    def initialize(attributes)
      super(
        attributes.merge(
          expressions: IceNine.deep_freeze(attributes.fetch(:expressions))
        )
      )
    end

    # Identification string
    #
    # @return [String]
    alias_method :identification, :id

  end # Test
end # Mutant
