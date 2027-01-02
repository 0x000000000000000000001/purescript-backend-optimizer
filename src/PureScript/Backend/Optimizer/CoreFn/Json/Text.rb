# frozen_string_literal: true
# Native Ruby text-to-CoreFn module parser matching Json/Text.go, Text.rs, Text.php, Text.py.
require "json"

def parseModuleTextImpl(fallback)
  ->(validate) do
    ->(print_error) do
      ->(_builders) do
        ->(text) do
          begin
            decoded = JSON.parse(text, allow_nan: false, max_nesting: false)
          rescue StandardError => exc
            return [0, exc.message]
          end
          unless ::Object.const_defined?(:CoreFnNativeJson)
            return fallback.call(text)
          end
          res = ::CoreFnNativeJson.decode_module_native(validate, decoded)
          return fallback.call(text) if res.nil?
          return [0, print_error.call(res[1])] if res[0] == 0
          res
        end
      end
    end
  end
end
