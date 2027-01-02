# frozen_string_literal: true
# Ruby fallback shims matching PureScript.Backend.Optimizer.CoreFn.js.

def compareQualifiedIdentImpl(reference)
  ->(a) { ->(b) { reference.call(a).call(b) } }
end

def eqQualifiedIdentImpl(reference)
  ->(a) { ->(b) { reference.call(a).call(b) } }
end
