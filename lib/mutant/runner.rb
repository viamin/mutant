# frozen_string_literal: true

module Mutant
  # Runner baseclass
  class Runner
    include Adamantium::Flat, Concord.new(:env)

    EMPTY_RESULT_BUILDER = lambda do |env|
      Result::Env.new(
        env:             env,
        runtime:         0.0,
        subject_results: []
      )
    end
    private_constant :EMPTY_RESULT_BUILDER

    # Run mutation analysis for an environment before freezing the runner
    def self.call(env)
      build(env).freeze.result
    end

    def self.build(env)
      runner = allocate
      runner.__send__(:initialize, env)
      runner.__send__(:run)
    end
    private_class_method :build

    attr_reader :result

  private

    # Execute analysis and cache the final result before freezing the runner
    def run
      reporter.start(env)
      analysis_result = run_mutation_analysis
      write_results(analysis_result)
      @result = analysis_result
      self
    end

    def write_results(result)
      Result::Env::IO.new(result).call
    rescue StandardError => error
      reporter.warn("Failed to write results: #{error.message}")
    end

    def run_mutation_analysis
      return EMPTY_RESULT_BUILDER.call(env).tap { |result| reporter.report(result) } if env.mutations.empty?

      run_parallel_analysis
    end

    def run_parallel_analysis
      result = nil
      driver = Parallel.async(mutation_test_config)

      result = with_signal_handlers { run_driver(driver) }
    rescue Interrupt
      result = driver&.stop&.payload
      raise
    ensure
      final_result = result || mutation_sink.status
      reporter.report(final_result)
    end

    def with_signal_handlers
      old_int  = Signal.trap('INT')  { raise Interrupt }
      old_term = Signal.trap('TERM') { raise Interrupt }
      yield
    ensure
      Signal.trap('INT', old_int) if old_int
      Signal.trap('TERM', old_term) if old_term
    end

    def run_driver(driver)
      loop do
        status = driver.wait_timeout(reporter.delay)
        break status.payload if status.done?
        reporter.progress(status)
      end
    end

    def mutation_test_config
      Parallel::Config.new(
        condition_variable: config.condition_variable,
        jobs:               jobs,
        mutex:              config.mutex,
        processor:          env.method(:kill),
        sink:               mutation_sink,
        source:             Parallel::Source::Array.new(mutations),
        thread:             config.thread
      )
    end

    def mutation_sink
      @mutation_sink ||= Sink.new(env)
    end

    def reporter
      env.config.reporter
    end

    def config
      env.config
    end

      def mutations
        return env.mutations unless config.test_outcome_analysis?

        env.mutations.first(config.test_outcome_analysis.max_mutations)
      end

      def jobs
        return config.jobs unless config.test_outcome_analysis?

        [config.jobs, config.test_outcome_analysis.max_workers].min
      end

  end # Runner
end # Mutant
