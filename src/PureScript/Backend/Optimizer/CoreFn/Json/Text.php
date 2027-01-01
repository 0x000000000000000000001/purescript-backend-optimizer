<?php
// Native PHP text-to-CoreFn module parser matching Json/Text.go and Json/Text.rs.

$parseModuleTextImpl = function ($fallback, $validate, $printError, $_builders, $text) {
    $fast = \PureScript\Backend\Optimizer\CoreFn\Json\_cfn_parse_module_text_fast($validate, $text);
    if ($fast !== null) {
        return $fast;
    }
    $decoded = \json_decode($text);
    if (\json_last_error() !== JSON_ERROR_NONE) {
        return new \Data\Either\Data_Either_Left(\json_last_error_msg());
    }
    $res = \PureScript\Backend\Optimizer\CoreFn\Json\_cfn_decode_module($validate, $decoded);
    if ($res instanceof \Data\Either\Data_Either_Left) {
        return new \Data\Either\Data_Either_Left($printError($res->value0));
    }
    return $res;
};

$exports['parseModuleTextImpl'] = $parseModuleTextImpl;
return $exports;
