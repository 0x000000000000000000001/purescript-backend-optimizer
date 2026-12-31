<?php
// Native PHP CoreFn JSON decoder matching PureScript.Backend.Optimizer.CoreFn.Json
// and PureScript.Backend.Optimizer.CoreFn.TypeTable (same architecture as Json.go / Json.rs).

if (!\function_exists(__NAMESPACE__ . '\\_cfn_decode_module')) {
    function _cfn_type_mismatch(string $msg) {
        return new \Data\Argonaut\Decode\Error\Data_Argonaut_Decode_Error_TypeMismatch($msg);
    }

    function _cfn_at_key(string $k, $err) {
        return new \Data\Argonaut\Decode\Error\Data_Argonaut_Decode_Error_AtKey($k, $err);
    }

    function _cfn_at_index(int $i, $err) {
        return new \Data\Argonaut\Decode\Error\Data_Argonaut_Decode_Error_AtIndex($i, $err);
    }

    function _cfn_missing() {
        return \Data\Argonaut\Decode\Error\Data_Argonaut_Decode_Error_MissingValue::$instance;
    }

    function _cfn_is_null($v): bool {
        return $v === null || (\is_object($v) && !($v instanceof \stdClass) && $v instanceof \JsonSerializable);
    }

    function _cfn_obj($v, &$err): ?\stdClass {
        if ($v instanceof \stdClass) {
            return $v;
        }
        if (\is_array($v) && !\array_is_list($v)) {
            return (object) $v;
        }
        $err = _cfn_type_mismatch('Object');
        return null;
    }

    function _cfn_arr($v, &$err): ?array {
        if (\is_array($v) && \array_is_list($v)) {
            return $v;
        }
        $err = _cfn_type_mismatch('Array');
        return null;
    }

    function _cfn_int($v, &$err): int {
        if (\is_int($v)) {
            if ($v >= -2147483648 && $v <= 2147483647) {
                return $v;
            }
            if ($v === 2147483648) {
                return -2147483648;
            }
            $err = _cfn_type_mismatch('Int');
            return 0;
        }
        if (\is_float($v)) {
            if (\is_finite($v) && \floor($v) === $v) {
                if ($v >= -2147483648.0 && $v <= 2147483647.0) {
                    return (int) $v;
                }
                if ($v === 2147483648.0) {
                    return -2147483648;
                }
            }
            $err = _cfn_type_mismatch('Int');
            return 0;
        }
        $err = _cfn_type_mismatch('Number');
        return 0;
    }

    function _cfn_tt_int($v, &$err): int {
        if (\is_int($v)) {
            if ($v >= -2147483648 && $v <= 2147483647) {
                return $v;
            }
            $err = _cfn_type_mismatch('Int');
            return 0;
        }
        if (\is_float($v)) {
            if (\is_finite($v) && \floor($v) === $v && $v >= -2147483648.0 && $v <= 2147483647.0) {
                return (int) $v;
            }
            $err = _cfn_type_mismatch('Int');
            return 0;
        }
        $err = _cfn_type_mismatch('Failed decode');
        return 0;
    }

    function _cfn_cp_to_utf8(int $cp): string {
        if ($cp < 0x80) {
            return \chr($cp);
        }
        if ($cp < 0x800) {
            return \chr(0xC0 | ($cp >> 6)) . \chr(0x80 | ($cp & 0x3F));
        }
        if ($cp < 0x10000) {
            return \chr(0xE0 | ($cp >> 12)) . \chr(0x80 | (($cp >> 6) & 0x3F)) . \chr(0x80 | ($cp & 0x3F));
        }
        return \chr(0xF0 | ($cp >> 18)) . \chr(0x80 | (($cp >> 12) & 0x3F)) . \chr(0x80 | (($cp >> 6) & 0x3F)) . \chr(0x80 | ($cp & 0x3F));
    }

    function _cfn_string_lit($v, &$err): string {
        if (\is_string($v)) {
            return $v;
        }
        if (\is_array($v) && \array_is_list($v)) {
            $out = '';
            $n = \count($v);
            for ($i = 0; $i < $n; $i++) {
                $e = null;
                $cp = _cfn_int($v[$i], $e);
                if ($e !== null || $cp < 0 || $cp > 0x10FFFF) {
                    $err = _cfn_type_mismatch('StringLiteral');
                    return '';
                }
                $out .= _cfn_cp_to_utf8($cp);
            }
            return $out;
        }
        $err = _cfn_type_mismatch('StringLiteral');
        return '';
    }

    function _cfn_tt_string($v, &$err): string {
        if (\is_string($v)) {
            return $v;
        }
        if (\is_array($v) && \array_is_list($v)) {
            $out = '';
            $n = \count($v);
            for ($i = 0; $i < $n; $i++) {
                $e = null;
                $cu = _cfn_tt_int($v[$i], $e);
                if ($e !== null || $cu < 0 || $cu > 0xFFFF) {
                    $err = _cfn_type_mismatch('Failed decode');
                    return '';
                }
                $out .= _cfn_cp_to_utf8($cu);
            }
            return $out;
        }
        $err = _cfn_type_mismatch('Failed decode');
        return '';
    }

    function _cfn_get(\stdClass $o, string $k, &$err) {
        if (isset($o->$k)) {
            return $o->$k;
        }
        if (\property_exists($o, $k)) {
            return $o->$k;
        }
        $err = _cfn_at_key($k, _cfn_missing());
        return null;
    }

    function _cfn_get_str(\stdClass $o, string $k, &$err): string {
        if (isset($o->$k)) {
            $v = $o->$k;
        } elseif (\property_exists($o, $k)) {
            $v = $o->$k;
        } else {
            $err = _cfn_at_key($k, _cfn_missing());
            return '';
        }
        if (\is_string($v)) {
            return $v;
        }
        $err = _cfn_at_key($k, _cfn_type_mismatch('String'));
        return '';
    }

    function _cfn_get_str_lit(\stdClass $o, string $k, &$err): string {
        if (isset($o->$k)) {
            $v = $o->$k;
        } elseif (\property_exists($o, $k)) {
            $v = $o->$k;
        } else {
            $err = _cfn_at_key($k, _cfn_missing());
            return '';
        }
        if (\is_string($v)) {
            return $v;
        }
        $e = null;
        $s = _cfn_string_lit($v, $e);
        if ($e !== null) {
            $err = _cfn_at_key($k, $e);
            return '';
        }
        return $s;
    }

    function _cfn_get_int(\stdClass $o, string $k, &$err): int {
        if (isset($o->$k)) {
            $v = $o->$k;
        } elseif (\property_exists($o, $k)) {
            $v = $o->$k;
        } else {
            $err = _cfn_at_key($k, _cfn_missing());
            return 0;
        }
        if (\is_int($v) && $v >= -2147483648 && $v <= 2147483647) {
            return $v;
        }
        $e = null;
        $n = _cfn_int($v, $e);
        if ($e !== null) {
            $err = _cfn_at_key($k, $e);
            return 0;
        }
        return $n;
    }

    function _cfn_str_array($v, &$err): ?array {
        if (!\is_array($v) || !\array_is_list($v)) {
            $err = _cfn_type_mismatch('Array');
            return null;
        }
        $n = \count($v);
        for ($i = 0; $i < $n; $i++) {
            if (!\is_string($v[$i])) {
                $err = _cfn_at_index($i, _cfn_type_mismatch('String'));
                return null;
            }
        }
        return $v;
    }

    function _cfn_int_array($v, &$err): ?array {
        if (!\is_array($v) || !\array_is_list($v)) {
            $err = _cfn_type_mismatch('Array');
            return null;
        }
        $out = [];
        $n = \count($v);
        for ($i = 0; $i < $n; $i++) {
            $el = $v[$i];
            if (\is_int($el) && $el >= -2147483648 && $el <= 2147483647) {
                $out[] = $el;
                continue;
            }
            $e = null;
            $iv = _cfn_int($el, $e);
            if ($e !== null) {
                $err = _cfn_at_index($i, $e);
                return null;
            }
            $out[] = $iv;
        }
        return $out;
    }

    function _cfn_mod_name($v, &$err): string {
        $arr = _cfn_str_array($v, $err);
        if ($err !== null) {
            return '';
        }
        return \implode('.', $arr);
    }

    function _cfn_source_pos($v, &$err): ?\stdClass {
        if (!\is_array($v) || !\array_is_list($v) || \count($v) !== 2) {
            $err = _cfn_type_mismatch('Tuple');
            return null;
        }
        $line = _cfn_int($v[0], $err);
        if ($err !== null) {
            return null;
        }
        $col = _cfn_int($v[1], $err);
        if ($err !== null) {
            return null;
        }
        return (object) ['line' => $line, 'column' => $col];
    }

    function _cfn_source_span(string $path, $v, &$err): ?\stdClass {
        $o = _cfn_obj($v, $err);
        if ($err !== null) {
            return null;
        }
        $sv = _cfn_get($o, 'start', $err);
        if ($err !== null) {
            return null;
        }
        $e = null;
        $start = _cfn_source_pos($sv, $e);
        if ($e !== null) {
            $err = _cfn_at_key('start', $e);
            return null;
        }
        $ev = _cfn_get($o, 'end', $err);
        if ($err !== null) {
            return null;
        }
        $end = _cfn_source_pos($ev, $e);
        if ($e !== null) {
            $err = _cfn_at_key('end', $e);
            return null;
        }
        return (object) ['path' => $path, 'start' => $start, 'end' => $end];
    }

    // ------------------------------------------------------------------
    // TypeTable decoder (matches PureScript.Backend.Optimizer.CoreFn.TypeTable)
    // ------------------------------------------------------------------
    function _cfn_tt_str_array($v, &$err): ?array {
        if (!\is_array($v) || !\array_is_list($v)) {
            $err = _cfn_type_mismatch('Failed decode');
            return null;
        }
        $out = [];
        $n = \count($v);
        for ($i = 0; $i < $n; $i++) {
            if (\is_string($v[$i])) {
                $out[] = $v[$i];
                continue;
            }
            $s = _cfn_tt_string($v[$i], $err);
            if ($err !== null) {
                return null;
            }
            $out[] = $s;
        }
        return $out;
    }

    function _cfn_tt_int_array($v, &$err): ?array {
        if (!\is_array($v) || !\array_is_list($v)) {
            $err = _cfn_type_mismatch('Failed decode');
            return null;
        }
        $out = [];
        $n = \count($v);
        for ($i = 0; $i < $n; $i++) {
            $el = $v[$i];
            if (\is_int($el) && $el >= -2147483648 && $el <= 2147483647) {
                $out[] = $el;
                continue;
            }
            $iv = _cfn_tt_int($el, $err);
            if ($err !== null) {
                return null;
            }
            $out[] = $iv;
        }
        return $out;
    }

    function _cfn_tt_static_expr(string $name) {
        return match ($name) {
            'Int' => \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Int::$instance,
            'Number' => \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Number::$instance,
            'String' => \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_String::$instance,
            'Char' => \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Char::$instance,
            'Boolean' => \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Boolean::$instance,
            'Unit' => \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Unit::$instance,
            'Any' => \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Any::$instance,
            default => null,
        };
    }

    function _cfn_tt_parse_ref($j): array {
        if (\is_string($j)) {
            $st = _cfn_tt_static_expr($j);
            return $st !== null ? [0, $st] : [-1, _cfn_type_mismatch('ExprType')];
        }
        if (\is_array($j) && \array_is_list($j)) {
            $e = null;
            $s = _cfn_tt_string($j, $e);
            if ($e === null) {
                $st = _cfn_tt_static_expr($s);
                return $st !== null ? [0, $st] : [-1, _cfn_type_mismatch('ExprType')];
            }
            return [-1, _cfn_type_mismatch('ExprType')];
        }
        if (!($j instanceof \stdClass)) {
            if (\is_array($j) && !\array_is_list($j)) {
                $j = (object) $j;
            } else {
                return [-1, _cfn_type_mismatch('ExprType')];
            }
        }
        $typeErr = null;
        if (isset($j->type) && \is_string($j->type)) {
            $t = $j->type;
        } else {
            $e = null;
            $tv = _cfn_get($j, 'type', $e);
            if ($e !== null) {
                $typeErr = $e;
                $t = null;
            } else {
                $e2 = null;
                $t = _cfn_tt_string($tv, $e2);
                if ($e2 !== null) {
                    $typeErr = _cfn_at_key('type', $e2);
                    $t = null;
                }
            }
        }
        if ($typeErr !== null) {
            if (isset($j->TypeVar) || \property_exists($j, 'TypeVar')) {
                $e2 = null;
                $tvName = _cfn_tt_string($j->TypeVar, $e2);
                if ($e2 !== null) {
                    return [-1, $e2];
                }
                return [0, new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_TypeVar($tvName)];
            }
            return [-1, $typeErr];
        }

        switch ($t) {
            case 'Int':
            case 'Number':
            case 'String':
            case 'Char':
            case 'Boolean':
            case 'Unit':
            case 'Any':
                return [0, _cfn_tt_static_expr($t)];
            case 'TypeVar':
                $e = null;
                $nv = _cfn_get($j, 'name', $e);
                if ($e !== null) return [-1, $e];
                $nm = _cfn_tt_string($nv, $e);
                if ($e !== null) return [-1, _cfn_at_key('name', $e)];
                return [0, new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_TypeVar($nm)];
            case 'TypeLevelString':
                $e = null;
                $vv = _cfn_get($j, 'value', $e);
                if ($e !== null) return [-1, $e];
                $vs = _cfn_tt_string($vv, $e);
                if ($e !== null) return [-1, _cfn_at_key('value', $e)];
                return [0, new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_TypeLevelString($vs)];
            case 'Adt':
                $e = null;
                $fv = _cfn_get($j, 'fqn', $e);
                if ($e !== null) return [-1, $e];
                $fqn = _cfn_tt_str_array($fv, $e);
                if ($e !== null) return [-1, _cfn_at_key('fqn', $e)];
                $av = _cfn_get($j, 'args', $e);
                if ($e !== null) return [-1, $e];
                $args = _cfn_tt_int_array($av, $e);
                if ($e !== null) return [-1, _cfn_at_key('args', $e)];
                return [1, \implode('.', $fqn), $fqn, $args];
            case 'TypeApp':
                $e = null;
                $cv = _cfn_get($j, 'constructor', $e);
                if ($e !== null) return [-1, $e];
                $cId = _cfn_tt_int($cv, $e);
                if ($e !== null) return [-1, _cfn_at_key('constructor', $e)];
                $ae = null;
                $av = _cfn_get($j, 'args', $ae);
                $args = null;
                if ($ae === null) {
                    $ae2 = null;
                    $args = _cfn_tt_int_array($av, $ae2);
                    if ($ae2 !== null) $ae = _cfn_at_key('args', $ae2);
                }
                return [2, $cId, $args, $ae];
            case 'Func':
                $e = null;
                $av = _cfn_get($j, 'args', $e);
                if ($e !== null) return [-1, $e];
                $args = _cfn_tt_int_array($av, $e);
                if ($e !== null) return [-1, _cfn_at_key('args', $e)];
                $rv = _cfn_get($j, 'ret', $e);
                if ($e !== null) return [-1, $e];
                $ret = _cfn_tt_int($rv, $e);
                if ($e !== null) return [-1, _cfn_at_key('ret', $e)];
                return [3, $args, $ret];
            case 'Array':
                $e = null;
                $ev = _cfn_get($j, 'element', $e);
                if ($e !== null) return [-1, $e];
                $el = _cfn_tt_int($ev, $e);
                if ($e !== null) return [-1, _cfn_at_key('element', $e)];
                return [4, $el];
            case 'Record':
                $e = null;
                $rv = _cfn_get($j, 'row', $e);
                if ($e !== null) return [-1, $e];
                $row = _cfn_tt_int($rv, $e);
                if ($e !== null) return [-1, _cfn_at_key('row', $e)];
                return [5, $row];
            case 'Row':
                $e = null;
                $fv = _cfn_get($j, 'fields', $e);
                if ($e !== null) return [-1, $e];
                if (!\is_array($fv) || !\array_is_list($fv)) {
                    return [-1, _cfn_at_key('fields', _cfn_type_mismatch('Failed decode'))];
                }
                $fields = [];
                foreach ($fv as $fj) {
                    if (!($fj instanceof \stdClass)) {
                        if (\is_array($fj) && !\array_is_list($fj)) $fj = (object) $fj;
                        else return [-1, _cfn_at_key('fields', _cfn_type_mismatch('Failed decode'))];
                    }
                    $lv = _cfn_get($fj, 'label', $e);
                    if ($e !== null) return [-1, _cfn_at_key('fields', $e)];
                    $lbl = _cfn_tt_string($lv, $e);
                    if ($e !== null) return [-1, _cfn_at_key('fields', _cfn_at_key('label', $e))];
                    $tv2 = _cfn_get($fj, 'type', $e);
                    if ($e !== null) return [-1, _cfn_at_key('fields', $e)];
                    $tid = _cfn_tt_int($tv2, $e);
                    if ($e !== null) return [-1, _cfn_at_key('fields', _cfn_at_key('type', $e))];
                    $fields[] = [$lbl, $tid];
                }
                $te = null;
                $tailId = null;
                if (isset($j->tail)) {
                    $tailId = _cfn_tt_int($j->tail, $te);
                } elseif (\property_exists($j, 'tail') && !_cfn_is_null($j->tail)) {
                    $tailId = _cfn_tt_int($j->tail, $te);
                }
                return [6, $fields, $tailId, $te];
            case 'ForAll':
                $e = null;
                $vv = _cfn_get($j, 'vars', $e);
                if ($e !== null) return [-1, $e];
                $vars = _cfn_tt_str_array($vv, $e);
                if ($e !== null) return [-1, _cfn_at_key('vars', $e)];
                $bv = _cfn_get($j, 'body', $e);
                if ($e !== null) return [-1, $e];
                $body = _cfn_tt_int($bv, $e);
                if ($e !== null) return [-1, _cfn_at_key('body', $e)];
                return [7, $vars, $body];
            case 'ConstrainedType':
                $e = null;
                $cv = _cfn_get($j, 'constraints', $e);
                if ($e !== null) return [-1, $e];
                if (!\is_array($cv) || !\array_is_list($cv)) {
                    return [-1, _cfn_at_key('constraints', _cfn_type_mismatch('Failed decode'))];
                }
                $consts = [];
                foreach ($cv as $cj) {
                    if (!($cj instanceof \stdClass)) {
                        if (\is_array($cj) && !\array_is_list($cj)) $cj = (object) $cj;
                        else return [-1, _cfn_at_key('constraints', _cfn_type_mismatch('Failed decode'))];
                    }
                    $fv2 = _cfn_get($cj, 'fqn', $e);
                    if ($e !== null) return [-1, _cfn_at_key('constraints', $e)];
                    $fqn2 = _cfn_tt_str_array($fv2, $e);
                    if ($e !== null) return [-1, _cfn_at_key('constraints', _cfn_at_key('fqn', $e))];
                    $av2 = _cfn_get($cj, 'args', $e);
                    if ($e !== null) return [-1, _cfn_at_key('constraints', $e)];
                    $args2 = _cfn_tt_int_array($av2, $e);
                    if ($e !== null) return [-1, _cfn_at_key('constraints', _cfn_at_key('args', $e))];
                    $consts[] = [$fqn2, $args2];
                }
                $be = null;
                $bodyId = 0;
                $bv2 = _cfn_get($j, 'body', $be);
                if ($be === null) {
                    $be2 = null;
                    $bodyId = _cfn_tt_int($bv2, $be2);
                    if ($be2 !== null) $be = _cfn_at_key('body', $be2);
                }
                return [8, $consts, $bodyId, $be];
            default:
                return [-1, _cfn_type_mismatch('ExprType')];
        }
    }

    function _cfn_tt_resolve_args(array $res, array $resErr, int $total, bool $force, array $ids, &$outVals, &$outErr): bool {
        $vals = [];
        $firstErr = null;
        foreach ($ids as $id) {
            if ($id >= 0 && $id < $total && isset($res[$id])) {
                if (isset($resErr[$id])) {
                    if ($firstErr === null) $firstErr = $resErr[$id];
                } else {
                    $vals[] = $res[$id];
                }
            } elseif ($force) {
                $vals[] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Any::$instance;
            } else {
                return false;
            }
        }
        if ($firstErr !== null) {
            $outErr = $firstErr;
            return true;
        }
        $outVals = $vals;
        return true;
    }

    function _cfn_tt_resolve_one(array $ref, array $res, array $resErr, int $total, bool $force, &$outVal, &$outErr): bool {
        $kind = $ref[0];
        if ($kind === -1) {
            $outErr = $ref[1];
            return true;
        }
        if ($kind === 0) {
            $outVal = $ref[1];
            return true;
        }
        $any = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Any::$instance;
        switch ($kind) {
            case 1: // Adt
                $vals = null; $err = null;
                if (!_cfn_tt_resolve_args($res, $resErr, $total, $force, $ref[3], $vals, $err)) return false;
                if ($err !== null) { $outErr = $err; return true; }
                $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ADT($ref[1], $ref[2], $vals);
                return true;
            case 2: // TypeApp
                $cId = $ref[1];
                if ($cId >= 0 && $cId < $total && isset($res[$cId])) {
                    if (isset($resErr[$cId])) { $outErr = $resErr[$cId]; return true; }
                    $cVal = $res[$cId];
                } elseif ($force) {
                    $cVal = $any;
                } else {
                    return false;
                }
                if ($ref[3] !== null) { $outErr = $ref[3]; return true; }
                $vals = null; $err = null;
                if (!_cfn_tt_resolve_args($res, $resErr, $total, $force, $ref[2], $vals, $err)) return false;
                if ($err !== null) { $outErr = $err; return true; }
                $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_TypeApp($cVal, $vals);
                return true;
            case 3: // Func
                $vals = null; $aErr = null;
                $argsOk = _cfn_tt_resolve_args($res, $resErr, $total, $force, $ref[1], $vals, $aErr);
                $retId = $ref[2];
                $retOk = false; $retVal = null; $rErr = null;
                if ($retId >= 0 && $retId < $total && isset($res[$retId])) {
                    $retOk = true;
                    if (isset($resErr[$retId])) $rErr = $resErr[$retId];
                    else $retVal = $res[$retId];
                } elseif ($force) {
                    $retOk = true;
                    $retVal = $any;
                }
                if ($argsOk && $aErr !== null) { $outErr = $aErr; return true; }
                if ($retOk && $rErr !== null) { $outErr = $rErr; return true; }
                if (!$argsOk || !$retOk) return false;
                $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Func($vals, $retVal);
                return true;
            case 4: // Array
                $elId = $ref[1];
                if ($elId >= 0 && $elId < $total && isset($res[$elId])) {
                    if (isset($resErr[$elId])) { $outErr = $resErr[$elId]; return true; }
                    $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Array($res[$elId]);
                    return true;
                }
                if ($force) {
                    $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Array($any);
                    return true;
                }
                return false;
            case 5: // Record
                $rId = $ref[1];
                if ($rId >= 0 && $rId < $total && isset($res[$rId])) {
                    if (isset($resErr[$rId])) { $outErr = $resErr[$rId]; return true; }
                    $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Record($res[$rId]);
                    return true;
                }
                if ($force) {
                    $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Record($any);
                    return true;
                }
                return false;
            case 6: // Row
                $tuples = [];
                $firstErr = null;
                foreach ($ref[1] as $f) {
                    $tid = $f[1];
                    if ($tid >= 0 && $tid < $total && isset($res[$tid])) {
                        if (isset($resErr[$tid])) {
                            if ($firstErr === null) $firstErr = $resErr[$tid];
                        } else {
                            $tuples[] = new \Data\Tuple\Data_Tuple_Tuple($f[0], $res[$tid]);
                        }
                    } elseif ($force) {
                        $tuples[] = new \Data\Tuple\Data_Tuple_Tuple($f[0], $any);
                    } else {
                        return false;
                    }
                }
                if ($firstErr !== null) { $outErr = $firstErr; return true; }
                if ($ref[3] !== null) { $outErr = $ref[3]; return true; }
                if ($ref[2] === null) {
                    $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Row($tuples, \Data\Maybe\Data_Maybe_Nothing::$instance);
                    return true;
                }
                $tailId = $ref[2];
                if ($tailId >= 0 && $tailId < $total && isset($res[$tailId])) {
                    if (isset($resErr[$tailId])) { $outErr = $resErr[$tailId]; return true; }
                    $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Row($tuples, new \Data\Maybe\Data_Maybe_Just($res[$tailId]));
                    return true;
                }
                if ($force) {
                    $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Row($tuples, new \Data\Maybe\Data_Maybe_Just($any));
                    return true;
                }
                return false;
            case 7: // ForAll
                $bId = $ref[2];
                if ($bId >= 0 && $bId < $total && isset($res[$bId])) {
                    if (isset($resErr[$bId])) { $outErr = $resErr[$bId]; return true; }
                    $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ForAll($ref[1], $res[$bId]);
                    return true;
                }
                if ($force) {
                    $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ForAll($ref[1], $any);
                    return true;
                }
                return false;
            case 8: // ConstrainedType
                $consts = [];
                $firstErr = null;
                foreach ($ref[1] as $c) {
                    $vals = null; $err = null;
                    if (!_cfn_tt_resolve_args($res, $resErr, $total, $force, $c[1], $vals, $err)) return false;
                    if ($err !== null) {
                        if ($firstErr === null) $firstErr = $err;
                    } else {
                        $consts[] = new \Data\Tuple\Data_Tuple_Tuple($c[0], $vals);
                    }
                }
                if ($firstErr !== null) { $outErr = $firstErr; return true; }
                if ($ref[3] !== null) { $outErr = $ref[3]; return true; }
                $bId = $ref[2];
                if ($bId >= 0 && $bId < $total && isset($res[$bId])) {
                    if (isset($resErr[$bId])) { $outErr = $resErr[$bId]; return true; }
                    $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ConstrainedType($consts, $res[$bId]);
                    return true;
                }
                if ($force) {
                    $outVal = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ConstrainedType($consts, $any);
                    return true;
                }
                return false;
        }
        return false;
    }

    function _cfn_tt_dfs(array $ttJson, int $id, int $total, array &$res, array &$visiting): bool {
        if ($id < 0 || $id >= $total) {
            return false;
        }
        if ($res[$id] !== null) {
            return true;
        }
        if ($visiting[$id]) {
            return false;
        }
        $visiting[$id] = true;
        $j = $ttJson[$id];
        if (\is_string($j)) {
            $st = _cfn_tt_static_expr($j);
            if ($st === null) {
                $visiting[$id] = false;
                return false;
            }
            $res[$id] = $st;
            $visiting[$id] = false;
            return true;
        }
        if (!($j instanceof \stdClass) || !isset($j->type) || !\is_string($j->type)) {
            $visiting[$id] = false;
            return false;
        }
        switch ($j->type) {
            case 'Int':
                $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Int::$instance;
                break;
            case 'Number':
                $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Number::$instance;
                break;
            case 'String':
                $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_String::$instance;
                break;
            case 'Char':
                $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Char::$instance;
                break;
            case 'Boolean':
                $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Boolean::$instance;
                break;
            case 'Unit':
                $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Unit::$instance;
                break;
            case 'Any':
                $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Any::$instance;
                break;
            case 'TypeVar':
                if (!isset($j->name) || !\is_string($j->name)) { $visiting[$id] = false; return false; }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_TypeVar($j->name);
                break;
            case 'TypeLevelString':
                if (!isset($j->value) || !\is_string($j->value)) { $visiting[$id] = false; return false; }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_TypeLevelString($j->value);
                break;
            case 'Adt':
                if (!isset($j->fqn, $j->args) || !\is_array($j->fqn) || !\array_is_list($j->fqn) || !\is_array($j->args) || !\array_is_list($j->args)) {
                    $visiting[$id] = false; return false;
                }
                $fqn = $j->fqn;
                foreach ($fqn as $s) {
                    if (!\is_string($s)) { $visiting[$id] = false; return false; }
                }
                $vals = [];
                foreach ($j->args as $aid) {
                    if (!\is_int($aid) || $aid < 0 || $aid >= $total) { $visiting[$id] = false; return false; }
                    if ($res[$aid] === null && !_cfn_tt_dfs($ttJson, $aid, $total, $res, $visiting)) {
                        $visiting[$id] = false; return false;
                    }
                    $vals[] = $res[$aid];
                }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ADT(\implode('.', $fqn), $fqn, $vals);
                break;
            case 'TypeApp':
                if (!isset($j->constructor, $j->args) || !\is_int($j->constructor) || !\is_array($j->args) || !\array_is_list($j->args)) {
                    $visiting[$id] = false; return false;
                }
                $cId = $j->constructor;
                if ($cId < 0 || $cId >= $total || ($res[$cId] === null && !_cfn_tt_dfs($ttJson, $cId, $total, $res, $visiting))) {
                    $visiting[$id] = false; return false;
                }
                $vals = [];
                foreach ($j->args as $aid) {
                    if (!\is_int($aid) || $aid < 0 || $aid >= $total) { $visiting[$id] = false; return false; }
                    if ($res[$aid] === null && !_cfn_tt_dfs($ttJson, $aid, $total, $res, $visiting)) {
                        $visiting[$id] = false; return false;
                    }
                    $vals[] = $res[$aid];
                }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_TypeApp($res[$cId], $vals);
                break;
            case 'Func':
                if (!isset($j->args, $j->ret) || !\is_array($j->args) || !\array_is_list($j->args) || !\is_int($j->ret)) {
                    $visiting[$id] = false; return false;
                }
                $vals = [];
                foreach ($j->args as $aid) {
                    if (!\is_int($aid) || $aid < 0 || $aid >= $total) { $visiting[$id] = false; return false; }
                    if ($res[$aid] === null && !_cfn_tt_dfs($ttJson, $aid, $total, $res, $visiting)) {
                        $visiting[$id] = false; return false;
                    }
                    $vals[] = $res[$aid];
                }
                $retId = $j->ret;
                if ($retId < 0 || $retId >= $total || ($res[$retId] === null && !_cfn_tt_dfs($ttJson, $retId, $total, $res, $visiting))) {
                    $visiting[$id] = false; return false;
                }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Func($vals, $res[$retId]);
                break;
            case 'Array':
                if (!isset($j->element) || !\is_int($j->element)) { $visiting[$id] = false; return false; }
                $elId = $j->element;
                if ($elId < 0 || $elId >= $total || ($res[$elId] === null && !_cfn_tt_dfs($ttJson, $elId, $total, $res, $visiting))) {
                    $visiting[$id] = false; return false;
                }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Array($res[$elId]);
                break;
            case 'Record':
                if (!isset($j->row) || !\is_int($j->row)) { $visiting[$id] = false; return false; }
                $rId = $j->row;
                if ($rId < 0 || $rId >= $total || ($res[$rId] === null && !_cfn_tt_dfs($ttJson, $rId, $total, $res, $visiting))) {
                    $visiting[$id] = false; return false;
                }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Record($res[$rId]);
                break;
            case 'Row':
                if (!isset($j->fields) || !\is_array($j->fields) || !\array_is_list($j->fields)) {
                    $visiting[$id] = false; return false;
                }
                $tuples = [];
                foreach ($j->fields as $fj) {
                    if (!($fj instanceof \stdClass) || !isset($fj->label, $fj->type) || !\is_string($fj->label) || !\is_int($fj->type)) {
                        $visiting[$id] = false; return false;
                    }
                    $tid = $fj->type;
                    if ($tid < 0 || $tid >= $total || ($res[$tid] === null && !_cfn_tt_dfs($ttJson, $tid, $total, $res, $visiting))) {
                        $visiting[$id] = false; return false;
                    }
                    $tuples[] = new \Data\Tuple\Data_Tuple_Tuple($fj->label, $res[$tid]);
                }
                if (!isset($j->tail)) {
                    if (\property_exists($j, 'tail') && !_cfn_is_null($j->tail)) {
                        $visiting[$id] = false; return false;
                    }
                    $tail = \Data\Maybe\Data_Maybe_Nothing::$instance;
                } elseif (\is_int($j->tail)) {
                    $tailId = $j->tail;
                    if ($tailId < 0 || $tailId >= $total || ($res[$tailId] === null && !_cfn_tt_dfs($ttJson, $tailId, $total, $res, $visiting))) {
                        $visiting[$id] = false; return false;
                    }
                    $tail = new \Data\Maybe\Data_Maybe_Just($res[$tailId]);
                } else {
                    $visiting[$id] = false; return false;
                }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Row($tuples, $tail);
                break;
            case 'ForAll':
                if (!isset($j->vars, $j->body) || !\is_array($j->vars) || !\array_is_list($j->vars) || !\is_int($j->body)) {
                    $visiting[$id] = false; return false;
                }
                foreach ($j->vars as $s) {
                    if (!\is_string($s)) { $visiting[$id] = false; return false; }
                }
                $bId = $j->body;
                if ($bId < 0 || $bId >= $total || ($res[$bId] === null && !_cfn_tt_dfs($ttJson, $bId, $total, $res, $visiting))) {
                    $visiting[$id] = false; return false;
                }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ForAll($j->vars, $res[$bId]);
                break;
            case 'ConstrainedType':
                if (!isset($j->constraints, $j->body) || !\is_array($j->constraints) || !\array_is_list($j->constraints) || !\is_int($j->body)) {
                    $visiting[$id] = false; return false;
                }
                $consts = [];
                foreach ($j->constraints as $cj) {
                    if (!($cj instanceof \stdClass) || !isset($cj->fqn, $cj->args) || !\is_array($cj->fqn) || !\array_is_list($cj->fqn) || !\is_array($cj->args) || !\array_is_list($cj->args)) {
                        $visiting[$id] = false; return false;
                    }
                    foreach ($cj->fqn as $s) {
                        if (!\is_string($s)) { $visiting[$id] = false; return false; }
                    }
                    $vals = [];
                    foreach ($cj->args as $aid) {
                        if (!\is_int($aid) || $aid < 0 || $aid >= $total) { $visiting[$id] = false; return false; }
                        if ($res[$aid] === null && !_cfn_tt_dfs($ttJson, $aid, $total, $res, $visiting)) {
                            $visiting[$id] = false; return false;
                        }
                        $vals[] = $res[$aid];
                    }
                    $consts[] = new \Data\Tuple\Data_Tuple_Tuple($cj->fqn, $vals);
                }
                $bId = $j->body;
                if ($bId < 0 || $bId >= $total || ($res[$bId] === null && !_cfn_tt_dfs($ttJson, $bId, $total, $res, $visiting))) {
                    $visiting[$id] = false; return false;
                }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ConstrainedType($consts, $res[$bId]);
                break;
            default:
                $visiting[$id] = false;
                return false;
        }
        $visiting[$id] = false;
        return true;
    }

    function _cfn_decode_type_table(array $ttJson, &$err): ?array {
        $total = \count($ttJson);
        if ($total === 0) {
            return [];
        }
        // Fast O(N) memoized DFS on packed vectors for acyclic valid type tables;
        // falls back to the exact fixed-point cycle/error solver on any cycle or error.
        $res = \array_fill(0, $total, null);
        $visiting = \array_fill(0, $total, false);
        $fastOk = true;
        for ($i = 0; $i < $total; $i++) {
            if ($res[$i] === null && !_cfn_tt_dfs($ttJson, $i, $total, $res, $visiting)) {
                $fastOk = false;
                break;
            }
        }
        if ($fastOk) {
            return $res;
        }
        $refs = [];
        $pending = [];
        $res = [];
        $resErr = [];
        for ($i = 0; $i < $total; $i++) {
            $ref = _cfn_tt_parse_ref($ttJson[$i]);
            $refs[$i] = $ref;
            if ($ref[0] === 0) {
                $res[$i] = $ref[1];
            } elseif ($ref[0] === -1) {
                $res[$i] = true;
                $resErr[$i] = $ref[1];
            } else {
                $pending[] = $i;
            }
        }
        while (!empty($pending)) {
            $changed = true;
            while ($changed && !empty($pending)) {
                $next = [];
                foreach ($pending as $ix) {
                    $val = null; $e = null;
                    if (_cfn_tt_resolve_one($refs[$ix], $res, $resErr, $total, false, $val, $e)) {
                        if ($e !== null) {
                            $res[$ix] = true;
                            $resErr[$ix] = $e;
                        } else {
                            $res[$ix] = $val;
                        }
                    } else {
                        $next[] = $ix;
                    }
                }
                $changed = \count($next) < \count($pending);
                $pending = $next;
            }
            if (!empty($pending)) {
                $ix = \array_shift($pending);
                $val = null; $e = null;
                if (_cfn_tt_resolve_one($refs[$ix], $res, $resErr, $total, true, $val, $e)) {
                    if ($e !== null) {
                        $res[$ix] = true;
                        $resErr[$ix] = $e;
                    } else {
                        $res[$ix] = $val;
                    }
                } else {
                    $res[$ix] = true;
                    $resErr[$ix] = _cfn_type_mismatch('Cycle');
                }
            }
        }
        $out = [];
        for ($i = 0; $i < $total; $i++) {
            if (isset($resErr[$i])) {
                $err = $resErr[$i];
                return null;
            }
            $out[] = $res[$i];
        }
        return $out;
    }

    // ------------------------------------------------------------------
    // CoreFn AST decoders
    // ------------------------------------------------------------------
    function _cfn_decode_meta($v, &$err) {
        $o = _cfn_obj($v, $err);
        if ($err !== null) return null;
        $typ = _cfn_get_str($o, 'metaType', $err);
        if ($err !== null) return null;
        switch ($typ) {
            case 'IsNewtype':
                return \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_IsNewtype::$instance;
            case 'IsTypeClassConstructor':
                return \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_IsTypeClassConstructor::$instance;
            case 'IsForeign':
                return \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_IsForeign::$instance;
            case 'IsWhere':
                return \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_IsWhere::$instance;
            case 'IsSyntheticApp':
                return \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_IsSyntheticApp::$instance;
            case 'IsConstructor':
                $ctStr = _cfn_get_str($o, 'constructorType', $err);
                if ($err !== null) return null;
                if ($ctStr === 'ProductType') {
                    $ct = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ProductType::$instance;
                } elseif ($ctStr === 'SumType') {
                    $ct = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_SumType::$instance;
                } else {
                    $err = _cfn_at_key('constructorType', _cfn_type_mismatch('ConstructorType'));
                    return null;
                }
                $iv = _cfn_get($o, 'identifiers', $err);
                if ($err !== null) return null;
                $e = null;
                $ids = _cfn_str_array($iv, $e);
                if ($e !== null) {
                    $err = _cfn_at_key('identifiers', $e);
                    return null;
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_IsConstructor($ct, $ids);
            default:
                $err = _cfn_type_mismatch('Meta');
                return null;
        }
    }

    function _cfn_decode_binding_id(string $moduleName, $v, &$err): ?\stdClass {
        if (\is_int($v)) {
            if ($v >= 0 && $v <= 2147483647) {
                return (object) ['moduleName' => $moduleName, 'bindingId' => $v];
            }
            $err = _cfn_type_mismatch('nonnegative source bindingId within Int range');
            return null;
        }
        if (\is_float($v)) {
            if (\is_finite($v) && \floor($v) === $v && $v >= 0.0 && $v <= 2147483647.0) {
                return (object) ['moduleName' => $moduleName, 'bindingId' => (int) $v];
            }
            $err = _cfn_type_mismatch('nonnegative source bindingId within Int range');
            return null;
        }
        $err = _cfn_type_mismatch('Number');
        return null;
    }

    final class _CfnCtx {
        public array $tt;
        public array $ttJust;
        public array $plainAnn;
        public array $metaPlainAnn;
        public int $ttCount;
        public ?string $modName;
        public object $emptySpan;
        public object $nothing;
        public object $plainAnnNone;
        public object $justTrue;
        public object $justFalse;
        public array $justInts;
        public array $modJust;
        public array $metaJust;
        public array $qualLocal;
        public array $qualMod;
        public object $litTrue;
        public object $litFalse;
        public array $seenBindings;
        public array $scope;
        public bool $validateUsage;

        public function __construct(?string $modName, array $tt, bool $validateUsage = false) {
            static $shared = null;
            if ($shared === null) {
                $nothing = \Data\Maybe\Data_Maybe_Nothing::$instance;
                $emptySpan = $GLOBALS['PureScript_Backend_Optimizer_CoreFn_emptySpan'];
                $justInts = [];
                for ($i = 0; $i <= 16; $i++) {
                    $justInts[$i] = new \Data\Maybe\Data_Maybe_Just($i);
                }
                $shared = [
                    $emptySpan,
                    $nothing,
                    (object) [
                        'span' => $emptySpan,
                        'meta' => $nothing,
                        'type' => $nothing,
                        'sourceUsage' => $nothing,
                    ],
                    new \Data\Maybe\Data_Maybe_Just(true),
                    new \Data\Maybe\Data_Maybe_Just(false),
                    $justInts,
                    [
                        'IsNewtype' => new \Data\Maybe\Data_Maybe_Just(\PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_IsNewtype::$instance),
                        'IsTypeClassConstructor' => new \Data\Maybe\Data_Maybe_Just(\PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_IsTypeClassConstructor::$instance),
                        'IsForeign' => new \Data\Maybe\Data_Maybe_Just(\PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_IsForeign::$instance),
                        'IsWhere' => new \Data\Maybe\Data_Maybe_Just(\PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_IsWhere::$instance),
                        'IsSyntheticApp' => new \Data\Maybe\Data_Maybe_Just(\PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_IsSyntheticApp::$instance),
                    ],
                    new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitBoolean(true),
                    new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitBoolean(false),
                ];
            }
            $n = \count($tt);
            $this->tt = $tt;
            $this->ttCount = $n;
            $this->ttJust = $n > 0 ? \array_fill(0, $n, null) : [];
            $this->plainAnn = $n > 0 ? \array_fill(0, $n, null) : [];
            $this->metaPlainAnn = [];
            $this->modName = $modName;
            $this->emptySpan = $shared[0];
            $this->nothing = $shared[1];
            $this->plainAnnNone = $shared[2];
            $this->justTrue = $shared[3];
            $this->justFalse = $shared[4];
            $this->justInts = $shared[5];
            $this->metaJust = $shared[6];
            $this->litTrue = $shared[7];
            $this->litFalse = $shared[8];
            $this->modJust = [];
            $this->qualLocal = [];
            $this->qualMod = [];
            $this->seenBindings = [];
            $this->scope = [];
            $this->validateUsage = $validateUsage;
        }
    }

    function _cfn_decode_ann(_CfnCtx $ctx, $v, &$err): ?\stdClass {
        if (!($v instanceof \stdClass)) {
            $v = _cfn_obj($v, $err);
            if ($err !== null) return null;
        }
        $nothing = $ctx->nothing;
        if (!isset($v->meta) && !isset($v->bindingUsage) && !isset($v->variableUse)) {
            if (!isset($v->type)) {
                return $ctx->plainAnnNone;
            }
            $tv = $v->type;
            if (\is_int($tv)) {
                if ($tv >= 0 && $tv < $ctx->ttCount) {
                    $ann = $ctx->plainAnn[$tv];
                    if ($ann !== null) {
                        return $ann;
                    }
                    $tj = $ctx->ttJust[$tv];
                    if ($tj === null) {
                        $tj = new \Data\Maybe\Data_Maybe_Just($ctx->tt[$tv]);
                        $ctx->ttJust[$tv] = $tj;
                    }
                    return $ctx->plainAnn[$tv] = (object) [
                        'span' => $ctx->emptySpan,
                        'meta' => $nothing,
                        'type' => $tj,
                        'sourceUsage' => $nothing,
                    ];
                }
                return $ctx->plainAnnNone;
            }
            if (_cfn_is_null($tv)) {
                return $ctx->plainAnnNone;
            }
            $e = null;
            $tid = _cfn_int($tv, $e);
            if ($e !== null) {
                $err = _cfn_at_key('type', $e);
                return null;
            }
            if ($tid >= 0 && $tid < $ctx->ttCount) {
                $ann = $ctx->plainAnn[$tid];
                if ($ann !== null) {
                    return $ann;
                }
                $tj = $ctx->ttJust[$tid];
                if ($tj === null) {
                    $tj = new \Data\Maybe\Data_Maybe_Just($ctx->tt[$tid]);
                    $ctx->ttJust[$tid] = $tj;
                }
                return $ctx->plainAnn[$tid] = (object) [
                    'span' => $ctx->emptySpan,
                    'meta' => $nothing,
                    'type' => $tj,
                    'sourceUsage' => $nothing,
                ];
            }
            return $ctx->plainAnnNone;
        }
        $meta = $nothing;
        if (isset($v->meta)) {
            $mv = $v->meta;
            if ($mv instanceof \stdClass && isset($mv->metaType) && \is_string($mv->metaType) && isset($ctx->metaJust[$mv->metaType])) {
                $meta = $ctx->metaJust[$mv->metaType];
            } elseif (!_cfn_is_null($mv)) {
                $e = null;
                $m = _cfn_decode_meta($mv, $e);
                if ($e !== null) {
                    $err = _cfn_at_key('meta', $e);
                    return null;
                }
                $meta = new \Data\Maybe\Data_Maybe_Just($m);
            }
        }
        $type_ = $nothing;
        if (isset($v->type)) {
            $tv = $v->type;
            if (\is_int($tv)) {
                if ($tv >= 0 && $tv < $ctx->ttCount) {
                    $tj = $ctx->ttJust[$tv];
                    if ($tj === null) {
                        $tj = new \Data\Maybe\Data_Maybe_Just($ctx->tt[$tv]);
                        $ctx->ttJust[$tv] = $tj;
                    }
                    $type_ = $tj;
                }
            } elseif (!_cfn_is_null($tv)) {
                $e = null;
                $tid = _cfn_int($tv, $e);
                if ($e !== null) {
                    $err = _cfn_at_key('type', $e);
                    return null;
                }
                if ($tid >= 0 && $tid < $ctx->ttCount) {
                    $tj = $ctx->ttJust[$tid];
                    if ($tj === null) {
                        $tj = new \Data\Maybe\Data_Maybe_Just($ctx->tt[$tid]);
                        $ctx->ttJust[$tid] = $tj;
                    }
                    $type_ = $tj;
                }
            }
        }
        $sourceUsage = $nothing;
        $moduleName = $ctx->modName;
        if ($moduleName !== null && (isset($v->bindingUsage) || isset($v->variableUse))) {
            $bu = $nothing;
            if (isset($v->bindingUsage) && !_cfn_is_null($v->bindingUsage)) {
                $bo = $v->bindingUsage;
                if (!($bo instanceof \stdClass)) {
                    $e = null;
                    $bo = _cfn_obj($bo, $e);
                    if ($e !== null) {
                        $err = _cfn_at_key('bindingUsage', $e);
                        return null;
                    }
                }
                if (isset($bo->bindingId) && \is_int($bo->bindingId) && $bo->bindingId >= 0 && $bo->bindingId <= 2147483647) {
                    $binding = (object) ['moduleName' => $moduleName, 'bindingId' => $bo->bindingId];
                } else {
                    $e = null;
                    $bidv = _cfn_get($bo, 'bindingId', $e);
                    if ($e !== null) {
                        $err = _cfn_at_key('bindingUsage', $e);
                        return null;
                    }
                    $e2 = null;
                    $binding = _cfn_decode_binding_id($moduleName, $bidv, $e2);
                    if ($e2 !== null) {
                        $err = _cfn_at_key('bindingUsage', _cfn_at_key('bindingId', $e2));
                        return null;
                    }
                }
                $maxUses = $nothing;
                if (isset($bo->maxUses) && !_cfn_is_null($bo->maxUses)) {
                    $muv = $bo->maxUses;
                    if (\is_int($muv) && $muv >= 0) {
                        if ($muv <= 16) {
                            $maxUses = $ctx->justInts[$muv];
                        } elseif ($muv <= 2147483647) {
                            $maxUses = new \Data\Maybe\Data_Maybe_Just($muv);
                        }
                    } elseif (\is_float($muv) && \is_finite($muv) && \floor($muv) === $muv && $muv >= 0.0) {
                        if ($muv <= 2147483647.0) {
                            $mi = (int) $muv;
                            $maxUses = $mi <= 16 ? $ctx->justInts[$mi] : new \Data\Maybe\Data_Maybe_Just($mi);
                        }
                    } else {
                        $err = _cfn_at_key('bindingUsage', _cfn_at_key('maxUses', \is_int($muv) || \is_float($muv) ? _cfn_type_mismatch('nonnegative integral maxUses') : _cfn_type_mismatch('Number')));
                        return null;
                    }
                }
                $esc = $nothing;
                if (isset($bo->hasEscapingUseContext) && !_cfn_is_null($bo->hasEscapingUseContext)) {
                    if (!\is_bool($bo->hasEscapingUseContext)) {
                        $err = _cfn_at_key('bindingUsage', _cfn_at_key('hasEscapingUseContext', _cfn_type_mismatch('Boolean')));
                        return null;
                    }
                    $esc = $bo->hasEscapingUseContext ? $ctx->justTrue : $ctx->justFalse;
                }
                $bu = new \Data\Maybe\Data_Maybe_Just((object) ['binding' => $binding, 'maxUses' => $maxUses, 'hasEscapingUseContext' => $esc]);
            }
            $vu = $nothing;
            if (isset($v->variableUse) && !_cfn_is_null($v->variableUse)) {
                $vo = $v->variableUse;
                if (!($vo instanceof \stdClass)) {
                    $e = null;
                    $vo = _cfn_obj($vo, $e);
                    if ($e !== null) {
                        $err = _cfn_at_key('variableUse', $e);
                        return null;
                    }
                }
                if (isset($vo->bindingId) && \is_int($vo->bindingId) && $vo->bindingId >= 0 && $vo->bindingId <= 2147483647) {
                    $binding = (object) ['moduleName' => $moduleName, 'bindingId' => $vo->bindingId];
                } else {
                    $e = null;
                    $bidv = _cfn_get($vo, 'bindingId', $e);
                    if ($e !== null) {
                        $err = _cfn_at_key('variableUse', $e);
                        return null;
                    }
                    $e2 = null;
                    $binding = _cfn_decode_binding_id($moduleName, $bidv, $e2);
                    if ($e2 !== null) {
                        $err = _cfn_at_key('variableUse', _cfn_at_key('bindingId', $e2));
                        return null;
                    }
                }
                $llu = $nothing;
                if (isset($vo->lastLocalUse) && !_cfn_is_null($vo->lastLocalUse)) {
                    if ($vo->lastLocalUse === true) {
                        $llu = $ctx->justTrue;
                    } elseif (\is_bool($vo->lastLocalUse)) {
                        $err = _cfn_at_key('variableUse', _cfn_at_key('lastLocalUse', _cfn_type_mismatch('lastLocalUse true or null')));
                        return null;
                    } else {
                        $err = _cfn_at_key('variableUse', _cfn_at_key('lastLocalUse', _cfn_type_mismatch('Boolean')));
                        return null;
                    }
                }
                $vu = new \Data\Maybe\Data_Maybe_Just((object) ['binding' => $binding, 'lastLocalUse' => $llu]);
            }
            if ($bu !== $nothing || $vu !== $nothing) {
                $sourceUsage = new \Data\Maybe\Data_Maybe_Just((object) ['bindingUsage' => $bu, 'variableUse' => $vu]);
            }
        }
        return (object) [
            'span' => $ctx->emptySpan,
            'meta' => $meta,
            'type' => $type_,
            'sourceUsage' => $sourceUsage,
        ];
    }

    function _cfn_decode_qualified(_CfnCtx $ctx, $v, &$err) {
        if ($v instanceof \stdClass) {
            $o = $v;
        } else {
            $o = _cfn_obj($v, $err);
            if ($err !== null) return null;
        }
        $mn = $ctx->nothing;
        if (isset($o->moduleName)) {
            $mv = $o->moduleName;
            if (\is_array($mv) && \array_is_list($mv)) {
                $n = \count($mv);
                $mnStr = null;
                if ($n === 2 && \is_string($mv[0]) && \is_string($mv[1])) {
                    $mnStr = $mv[0] . '.' . $mv[1];
                } elseif ($n === 3 && \is_string($mv[0]) && \is_string($mv[1]) && \is_string($mv[2])) {
                    $mnStr = $mv[0] . '.' . $mv[1] . '.' . $mv[2];
                } elseif ($n === 1 && \is_string($mv[0])) {
                    $mnStr = $mv[0];
                } else {
                    $e = null;
                    $mnStr = _cfn_mod_name($mv, $e);
                    if ($e !== null) {
                        $err = _cfn_at_key('moduleName', $e);
                        return null;
                    }
                }
                $mn = $ctx->modJust[$mnStr] ?? ($ctx->modJust[$mnStr] = new \Data\Maybe\Data_Maybe_Just($mnStr));
            } elseif (!_cfn_is_null($mv)) {
                $e = null;
                $s = _cfn_mod_name($mv, $e);
                if ($e !== null) {
                    $err = _cfn_at_key('moduleName', $e);
                    return null;
                }
                $mn = $ctx->modJust[$s] ?? ($ctx->modJust[$s] = new \Data\Maybe\Data_Maybe_Just($s));
            }
        }
        if (isset($o->identifier) && \is_string($o->identifier)) {
            $id = $o->identifier;
        } else {
            $id = _cfn_get_str($o, 'identifier', $err);
            if ($err !== null) return null;
        }
        if ($mn === $ctx->nothing) {
            return $ctx->qualLocal[$id] ?? ($ctx->qualLocal[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Qualified($mn, $id));
        }
        $mnStrKey = $mn->value0;
        return $ctx->qualMod[$mnStrKey][$id] ?? ($ctx->qualMod[$mnStrKey][$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Qualified($mn, $id));
    }

    function _cfn_decode_record_props(_CfnCtx $ctx, bool $isExpr, $v, &$err): ?array {
        $arr = _cfn_arr($v, $err);
        if ($err !== null) return null;
        $out = [];
        $n = \count($arr);
        for ($i = 0; $i < $n; $i++) {
            $pair = $arr[$i];
            if (!\is_array($pair) || !\array_is_list($pair) || \count($pair) !== 2) {
                $err = _cfn_at_index($i, _cfn_type_mismatch('Tuple'));
                return null;
            }
            $e = null;
            $k = \is_string($pair[0]) ? $pair[0] : _cfn_string_lit($pair[0], $e);
            if ($e !== null) {
                $err = _cfn_at_index($i, $e);
                return null;
            }
            $val = $isExpr ? _cfn_decode_expr($ctx, $pair[1], $e) : _cfn_decode_binder($ctx, $pair[1], $e);
            if ($e !== null) {
                $err = _cfn_at_index($i, $e);
                return null;
            }
            $out[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Prop($k, $val);
        }
        return $out;
    }

    function _cfn_decode_literal(_CfnCtx $ctx, bool $isExpr, $v, &$err) {
        $o = $v instanceof \stdClass ? $v : _cfn_obj($v, $err);
        if ($err !== null) return null;
        $typ = (isset($o->literalType) && \is_string($o->literalType)) ? $o->literalType : _cfn_get_str($o, 'literalType', $err);
        if ($err !== null) return null;
        switch ($typ) {
            case 'IntLiteral':
                $n = (isset($o->value) && \is_int($o->value) && $o->value >= -2147483648 && $o->value <= 2147483647) ? $o->value : _cfn_get_int($o, 'value', $err);
                if ($err !== null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitInt($n);
            case 'NumberLiteral':
                $val = isset($o->value) ? $o->value : _cfn_get($o, 'value', $err);
                if ($err !== null) return null;
                if (\is_float($val)) $num = $val;
                elseif (\is_int($val)) $num = (float) $val;
                else { $err = _cfn_at_key('value', _cfn_type_mismatch('Number')); return null; }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitNumber($num);
            case 'StringLiteral':
                $s = (isset($o->value) && \is_string($o->value)) ? $o->value : _cfn_get_str_lit($o, 'value', $err);
                if ($err !== null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitString($s);
            case 'CharLiteral':
                $s = (isset($o->value) && \is_string($o->value)) ? $o->value : _cfn_get_str($o, 'value', $err);
                if ($err !== null) return null;
                $len = \strlen($s);
                if ($len === 1) {
                    return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitChar($s);
                }
                if ($len > 1 && $len <= 3) {
                    $b0 = \ord($s[0]);
                    if (($len === 2 && ($b0 & 0xE0) === 0xC0) || ($len === 3 && ($b0 & 0xF0) === 0xE0)) {
                        return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitChar($s);
                    }
                }
                $err = _cfn_type_mismatch('Char');
                return null;
            case 'BooleanLiteral':
                $val = isset($o->value) ? $o->value : _cfn_get($o, 'value', $err);
                if ($err !== null) return null;
                if (!\is_bool($val)) { $err = _cfn_at_key('value', _cfn_type_mismatch('Boolean')); return null; }
                return $val ? $ctx->litTrue : $ctx->litFalse;
            case 'ArrayLiteral':
                $val = isset($o->value) ? $o->value : _cfn_get($o, 'value', $err);
                if ($err !== null) return null;
                $e = null;
                $arr = _cfn_arr($val, $e);
                if ($e !== null) { $err = _cfn_at_key('value', $e); return null; }
                $out = [];
                $n = \count($arr);
                for ($i = 0; $i < $n; $i++) {
                    $el = $isExpr ? _cfn_decode_expr($ctx, $arr[$i], $e) : _cfn_decode_binder($ctx, $arr[$i], $e);
                    if ($e !== null) { $err = _cfn_at_key('value', _cfn_at_index($i, $e)); return null; }
                    $out[] = $el;
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitArray($out);
            case 'ObjectLiteral':
                $val = isset($o->value) ? $o->value : _cfn_get($o, 'value', $err);
                if ($err !== null) return null;
                $e = null;
                $props = _cfn_decode_record_props($ctx, $isExpr, $val, $e);
                if ($e !== null) { $err = _cfn_at_key('value', $e); return null; }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitRecord($props);
            default:
                $err = _cfn_type_mismatch('Literal');
                return null;
        }
    }

    function _cfn_decode_binder(_CfnCtx $ctx, $v, &$err) {
        $o = $v instanceof \stdClass ? $v : _cfn_obj($v, $err);
        if ($err !== null) return null;
        $e = null;
        $av = $o->annotation ?? null;
        if ($av instanceof \stdClass && !isset($av->meta) && !isset($av->bindingUsage) && !isset($av->variableUse) && isset($av->type) && \is_int($av->type) && isset($ctx->plainAnn[$av->type])) {
            $ann = $ctx->plainAnn[$av->type];
        } else {
            if ($av === null && !\property_exists($o, 'annotation')) {
                $err = _cfn_at_key('annotation', _cfn_missing());
                return null;
            }
            $ann = _cfn_decode_ann($ctx, $av, $e);
            if ($e !== null) { $err = _cfn_at_key('annotation', $e); return null; }
        }
        $typ = (isset($o->binderType) && \is_string($o->binderType)) ? $o->binderType : _cfn_get_str($o, 'binderType', $err);
        if ($err !== null) return null;
        switch ($typ) {
            case 'NullBinder':
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderNull($ann);
            case 'VarBinder':
                $id = (isset($o->identifier) && \is_string($o->identifier)) ? $o->identifier : _cfn_get_str($o, 'identifier', $err);
                if ($err !== null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderVar($ann, $id);
            case 'LiteralBinder':
                $lv = isset($o->literal) ? $o->literal : _cfn_get($o, 'literal', $err);
                if ($err !== null) return null;
                $lit = _cfn_decode_literal($ctx, false, $lv, $e);
                if ($e !== null) { $err = _cfn_at_key('literal', $e); return null; }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderLit($ann, $lit);
            case 'ConstructorBinder':
                $tv = isset($o->typeName) ? $o->typeName : _cfn_get($o, 'typeName', $err);
                if ($err !== null) return null;
                $tyn = _cfn_decode_qualified($ctx, $tv, $e);
                if ($e !== null) { $err = _cfn_at_key('typeName', $e); return null; }
                $cv = isset($o->name) ? $o->name : (isset($o->constructorName) ? $o->constructorName : null);
                if ($cv === null && !\property_exists($o, 'name') && !\property_exists($o, 'constructorName')) {
                    $err = _cfn_at_key('constructorName', _cfn_missing());
                    return null;
                }
                $ckey = (\property_exists($o, 'name')) ? 'name' : 'constructorName';
                $ctn = _cfn_decode_qualified($ctx, $cv, $e);
                if ($e !== null) {
                    if ($ckey === 'name' && \property_exists($o, 'constructorName')) {
                        $e = null;
                        $ctn = _cfn_decode_qualified($ctx, $o->constructorName, $e);
                        if ($e !== null) { $err = _cfn_at_key('constructorName', $e); return null; }
                    } else {
                        $err = _cfn_at_key($ckey, $e);
                        return null;
                    }
                }
                $bv = isset($o->binders) ? $o->binders : _cfn_get($o, 'binders', $err);
                if ($err !== null) return null;
                $barr = _cfn_arr($bv, $e);
                if ($e !== null) { $err = _cfn_at_key('binders', $e); return null; }
                $binders = [];
                $n = \count($barr);
                for ($i = 0; $i < $n; $i++) {
                    $b = _cfn_decode_binder($ctx, $barr[$i], $e);
                    if ($e !== null) { $err = _cfn_at_key('binders', _cfn_at_index($i, $e)); return null; }
                    $binders[] = $b;
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderConstructor($ann, $tyn, $ctn, $binders);
            case 'NamedBinder':
                $id = (isset($o->identifier) && \is_string($o->identifier)) ? $o->identifier : _cfn_get_str($o, 'identifier', $err);
                if ($err !== null) return null;
                $bv = isset($o->binder) ? $o->binder : _cfn_get($o, 'binder', $err);
                if ($err !== null) return null;
                $b = _cfn_decode_binder($ctx, $bv, $e);
                if ($e !== null) { $err = _cfn_at_key('binder', $e); return null; }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderNamed($ann, $id, $b);
            default:
                $err = _cfn_type_mismatch('Binder');
                return null;
        }
    }

    function _cfn_decode_binding(_CfnCtx $ctx, \stdClass $o, &$err) {
        $av = isset($o->annotation) ? $o->annotation : _cfn_get($o, 'annotation', $err);
        if ($err !== null) return null;
        $e = null;
        $ann = _cfn_decode_ann($ctx, $av, $e);
        if ($e !== null) { $err = _cfn_at_key('annotation', $e); return null; }
        $id = (isset($o->identifier) && \is_string($o->identifier)) ? $o->identifier : _cfn_get_str($o, 'identifier', $err);
        if ($err !== null) return null;
        $ev = isset($o->expression) ? $o->expression : _cfn_get($o, 'expression', $err);
        if ($err !== null) return null;
        $expr = _cfn_decode_expr($ctx, $ev, $e);
        if ($e !== null) { $err = _cfn_at_key('expression', $e); return null; }
        return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Binding($ann, $id, $expr);
    }

    function _cfn_decode_bind(_CfnCtx $ctx, $v, &$err) {
        $o = $v instanceof \stdClass ? $v : _cfn_obj($v, $err);
        if ($err !== null) return null;
        $typ = (isset($o->bindType) && \is_string($o->bindType)) ? $o->bindType : _cfn_get_str($o, 'bindType', $err);
        if ($err !== null) return null;
        if ($typ === 'NonRec') {
            $b = _cfn_decode_binding($ctx, $o, $err);
            if ($err !== null) return null;
            return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_NonRec($b);
        }
        if ($typ === 'Rec') {
            $bv = isset($o->binds) ? $o->binds : _cfn_get($o, 'binds', $err);
            if ($err !== null) return null;
            $e = null;
            $arr = _cfn_arr($bv, $e);
            if ($e !== null) { $err = _cfn_at_key('binds', $e); return null; }
            $out = [];
            $n = \count($arr);
            for ($i = 0; $i < $n; $i++) {
                $bo = $arr[$i] instanceof \stdClass ? $arr[$i] : _cfn_obj($arr[$i], $e);
                if ($e !== null) { $err = _cfn_at_key('binds', _cfn_at_index($i, $e)); return null; }
                $b = _cfn_decode_binding($ctx, $bo, $e);
                if ($e !== null) { $err = _cfn_at_key('binds', _cfn_at_index($i, $e)); return null; }
                $out[] = $b;
            }
            return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Rec($out);
        }
        $err = _cfn_type_mismatch('Bind');
        return null;
    }

    function _cfn_decode_expr(_CfnCtx $ctx, $v, &$err) {
        if (!($v instanceof \stdClass)) {
            $v = _cfn_obj($v, $err);
            if ($err !== null) return null;
        }
        $e = null;
        $av = $v->annotation ?? null;
        if ($av instanceof \stdClass && !isset($av->meta) && !isset($av->bindingUsage) && !isset($av->variableUse) && isset($av->type) && \is_int($av->type) && isset($ctx->plainAnn[$av->type])) {
            $ann = $ctx->plainAnn[$av->type];
        } else {
            if ($av === null && !\property_exists($v, 'annotation')) {
                $err = _cfn_at_key('annotation', _cfn_missing());
                return null;
            }
            $ann = _cfn_decode_ann($ctx, $av, $e);
            if ($e !== null) { $err = _cfn_at_key('annotation', $e); return null; }
        }
        if (isset($v->type) && \is_string($v->type)) {
            $typ = $v->type;
        } else {
            $typ = _cfn_get_str($v, 'type', $err);
            if ($err !== null) return null;
        }
        switch ($typ) {
            case 'Var':
                $vv = isset($v->value) ? $v->value : _cfn_get($v, 'value', $err);
                if ($err !== null) return null;
                $q = _cfn_decode_qualified($ctx, $vv, $e);
                if ($e !== null) { $err = _cfn_at_key('value', $e); return null; }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprVar($ann, $q);
            case 'App':
                $fnv = isset($v->abstraction) ? $v->abstraction : _cfn_get($v, 'abstraction', $err);
                if ($err !== null) return null;
                $fn = _cfn_decode_expr($ctx, $fnv, $e);
                if ($e !== null) { $err = _cfn_at_key('abstraction', $e); return null; }
                $argv = isset($v->argument) ? $v->argument : _cfn_get($v, 'argument', $err);
                if ($err !== null) return null;
                $arg = _cfn_decode_expr($ctx, $argv, $e);
                if ($e !== null) { $err = _cfn_at_key('argument', $e); return null; }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprApp($ann, $fn, $arg);
            case 'TypeApp':
                $ev = isset($v->expression) ? $v->expression : _cfn_get($v, 'expression', $err);
                if ($err !== null) return null;
                $ex = _cfn_decode_expr($ctx, $ev, $e);
                if ($e !== null) { $err = _cfn_at_key('expression', $e); return null; }
                $tid = (isset($v->typeArgument) && \is_int($v->typeArgument)) ? $v->typeArgument : _cfn_get_int($v, 'typeArgument', $err);
                if ($err !== null) return null;
                if ($tid < 0 || $tid >= $ctx->ttCount) {
                    $err = _cfn_type_mismatch('ExprTypeApp');
                    return null;
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprTypeApp($ann, $ex, $ctx->tt[$tid]);
            case 'Abs':
                $argName = (isset($v->argument) && \is_string($v->argument)) ? $v->argument : _cfn_get_str($v, 'argument', $err);
                if ($err !== null) return null;
                $bv = isset($v->body) ? $v->body : _cfn_get($v, 'body', $err);
                if ($err !== null) return null;
                $body = _cfn_decode_expr($ctx, $bv, $e);
                if ($e !== null) { $err = _cfn_at_key('body', $e); return null; }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprAbs($ann, $argName, $body);
            case 'Literal':
                $vv = isset($v->value) ? $v->value : _cfn_get($v, 'value', $err);
                if ($err !== null) return null;
                $lit = _cfn_decode_literal($ctx, true, $vv, $e);
                if ($e !== null) { $err = _cfn_at_key('value', $e); return null; }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprLit($ann, $lit);
            case 'Accessor':
                $ev = isset($v->expression) ? $v->expression : _cfn_get($v, 'expression', $err);
                if ($err !== null) return null;
                $ex = _cfn_decode_expr($ctx, $ev, $e);
                if ($e !== null) { $err = _cfn_at_key('expression', $e); return null; }
                $fn = (isset($v->fieldName) && \is_string($v->fieldName)) ? $v->fieldName : _cfn_get_str_lit($v, 'fieldName', $err);
                if ($err !== null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprAccessor($ann, $ex, $fn);
            case 'Case':
                $csv = isset($v->caseExpressions) ? $v->caseExpressions : _cfn_get($v, 'caseExpressions', $err);
                if ($err !== null) return null;
                $csArr = _cfn_arr($csv, $e);
                if ($e !== null) { $err = _cfn_at_key('caseExpressions', $e); return null; }
                $cs = [];
                $cn = \count($csArr);
                for ($i = 0; $i < $cn; $i++) {
                    $ce = _cfn_decode_expr($ctx, $csArr[$i], $e);
                    if ($e !== null) { $err = _cfn_at_key('caseExpressions', _cfn_at_index($i, $e)); return null; }
                    $cs[] = $ce;
                }
                $casv = isset($v->caseAlternatives) ? $v->caseAlternatives : _cfn_get($v, 'caseAlternatives', $err);
                if ($err !== null) return null;
                $casArr = _cfn_arr($casv, $e);
                if ($e !== null) { $err = _cfn_at_key('caseAlternatives', $e); return null; }
                $cas = [];
                $an = \count($casArr);
                for ($i = 0; $i < $an; $i++) {
                    $ao = $casArr[$i] instanceof \stdClass ? $casArr[$i] : _cfn_obj($casArr[$i], $e);
                    if ($e !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, $e)); return null; }
                    $bv = isset($ao->binders) ? $ao->binders : _cfn_get($ao, 'binders', $e);
                    if ($e !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, $e)); return null; }
                    $e2 = null;
                    $bArr = _cfn_arr($bv, $e2);
                    if ($e2 !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, _cfn_at_key('binders', $e2))); return null; }
                    $binders = [];
                    $bn = \count($bArr);
                    for ($j = 0; $j < $bn; $j++) {
                        $b = _cfn_decode_binder($ctx, $bArr[$j], $e2);
                        if ($e2 !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, _cfn_at_key('binders', _cfn_at_index($j, $e2)))); return null; }
                        $binders[] = $b;
                    }
                    $gv = isset($ao->isGuarded) ? $ao->isGuarded : _cfn_get($ao, 'isGuarded', $e);
                    if ($e !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, $e)); return null; }
                    if (!\is_bool($gv)) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, _cfn_at_key('isGuarded', _cfn_type_mismatch('Boolean')))); return null; }
                    if ($gv) {
                        $esv = isset($ao->expressions) ? $ao->expressions : _cfn_get($ao, 'expressions', $e);
                        if ($e !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, $e)); return null; }
                        $gArr = _cfn_arr($esv, $e2);
                        if ($e2 !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, _cfn_at_key('expressions', $e2))); return null; }
                        $guards = [];
                        $gn = \count($gArr);
                        for ($j = 0; $j < $gn; $j++) {
                            $go = $gArr[$j] instanceof \stdClass ? $gArr[$j] : _cfn_obj($gArr[$j], $e2);
                            if ($e2 !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, _cfn_at_key('expressions', _cfn_at_index($j, $e2)))); return null; }
                            $ggv = isset($go->guard) ? $go->guard : _cfn_get($go, 'guard', $e2);
                            if ($e2 !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, _cfn_at_key('expressions', _cfn_at_index($j, $e2)))); return null; }
                            $e3 = null;
                            $gExpr = _cfn_decode_expr($ctx, $ggv, $e3);
                            if ($e3 !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, _cfn_at_key('expressions', _cfn_at_index($j, _cfn_at_key('guard', $e3))))); return null; }
                            $gev = isset($go->expression) ? $go->expression : _cfn_get($go, 'expression', $e2);
                            if ($e2 !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, _cfn_at_key('expressions', _cfn_at_index($j, $e2)))); return null; }
                            $bExpr = _cfn_decode_expr($ctx, $gev, $e3);
                            if ($e3 !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, _cfn_at_key('expressions', _cfn_at_index($j, _cfn_at_key('expression', $e3))))); return null; }
                            $guards[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Guard($gExpr, $bExpr);
                        }
                        $cas[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_CaseAlternative(
                            $binders,
                            new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Guarded($guards)
                        );
                    } else {
                        $eev = isset($ao->expression) ? $ao->expression : _cfn_get($ao, 'expression', $e);
                        if ($e !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, $e)); return null; }
                        $resExpr = _cfn_decode_expr($ctx, $eev, $e2);
                        if ($e2 !== null) { $err = _cfn_at_key('caseAlternatives', _cfn_at_index($i, _cfn_at_key('expression', $e2))); return null; }
                        $cas[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_CaseAlternative(
                            $binders,
                            new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Unconditional($resExpr)
                        );
                    }
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprCase($ann, $cs, $cas);
            case 'Let':
                $bsv = isset($v->binds) ? $v->binds : _cfn_get($v, 'binds', $err);
                if ($err !== null) return null;
                $bsArr = _cfn_arr($bsv, $e);
                if ($e !== null) { $err = _cfn_at_key('binds', $e); return null; }
                $bs = [];
                $bn = \count($bsArr);
                for ($i = 0; $i < $bn; $i++) {
                    $b = _cfn_decode_bind($ctx, $bsArr[$i], $e);
                    if ($e !== null) { $err = _cfn_at_key('binds', _cfn_at_index($i, $e)); return null; }
                    $bs[] = $b;
                }
                $ev = isset($v->expression) ? $v->expression : _cfn_get($v, 'expression', $err);
                if ($err !== null) return null;
                $ex = _cfn_decode_expr($ctx, $ev, $e);
                if ($e !== null) { $err = _cfn_at_key('expression', $e); return null; }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprLet($ann, $bs, $ex);
            case 'ObjectUpdate':
                $ev = isset($v->expression) ? $v->expression : _cfn_get($v, 'expression', $err);
                if ($err !== null) return null;
                $ex = _cfn_decode_expr($ctx, $ev, $e);
                if ($e !== null) { $err = _cfn_at_key('expression', $e); return null; }
                $uv = isset($v->updates) ? $v->updates : _cfn_get($v, 'updates', $err);
                if ($err !== null) return null;
                $us = _cfn_decode_record_props($ctx, true, $uv, $e);
                if ($e !== null) { $err = _cfn_at_key('updates', $e); return null; }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprUpdate($ann, $ex, $us);
            case 'Constructor':
                $tyn = (isset($v->typeName) && \is_string($v->typeName)) ? $v->typeName : _cfn_get_str($v, 'typeName', $err);
                if ($err !== null) return null;
                $con = null;
                if (isset($v->name) && \is_string($v->name)) {
                    $con = $v->name;
                } elseif (isset($v->constructorName) && \is_string($v->constructorName)) {
                    $con = $v->constructorName;
                } else {
                    $con = _cfn_get_str($v, 'constructorName', $err);
                    if ($err !== null) return null;
                }
                $fv = isset($v->fields) ? $v->fields : (isset($v->fieldNames) ? $v->fieldNames : null);
                if ($fv === null) {
                    $fv = _cfn_get($v, 'fieldNames', $err);
                    if ($err !== null) return null;
                }
                $farr = _cfn_arr($fv, $e);
                if ($e !== null) { $err = _cfn_at_key('fieldNames', $e); return null; }
                $fields = [];
                $fn = \count($farr);
                for ($i = 0; $i < $fn; $i++) {
                    $fields[] = \is_string($farr[$i]) ? $farr[$i] : _cfn_string_lit($farr[$i], $e);
                    if ($e !== null) { $err = _cfn_at_key('fieldNames', _cfn_at_index($i, $e)); return null; }
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprConstructor($ann, $tyn, $con, $fields);
            default:
                $err = _cfn_type_mismatch('Expr');
                return null;
        }
    }

    function _cfn_decode_module($validate, $json) {
        $gcWas = \gc_enabled();
        if ($gcWas) {
            \gc_disable();
        }
        try {
            return _cfn_decode_module_inner($validate, $json);
        } finally {
            if ($gcWas) {
                \gc_enable();
            }
        }
    }

    function _cfn_decode_module_inner($validate, $json) {
        $err = null;
        $o = _cfn_obj($json, $err);
        if ($err !== null) return new \Data\Either\Data_Either_Left($err);

        $mnv = _cfn_get($o, 'moduleName', $err);
        if ($err !== null) return new \Data\Either\Data_Either_Left($err);
        $e = null;
        $modName = _cfn_mod_name($mnv, $e);
        if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('moduleName', $e));

        $tt = [];
        if (isset($o->typeTable) && !_cfn_is_null($o->typeTable)) {
            $ttArr = _cfn_arr($o->typeTable, $e);
            if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('typeTable', $e));
            $tt = _cfn_decode_type_table($ttArr, $e);
            if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('typeTable', $e));
        }

        $ctx = new _CfnCtx($modName, $tt);

        $path = _cfn_get_str($o, 'modulePath', $err);
        if ($err !== null) return new \Data\Either\Data_Either_Left($err);

        $spv = _cfn_get($o, 'sourceSpan', $err);
        if ($err !== null) return new \Data\Either\Data_Either_Left($err);
        $span = _cfn_source_span($path, $spv, $e);
        if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('sourceSpan', $e));

        $impv = _cfn_get($o, 'imports', $err);
        if ($err !== null) return new \Data\Either\Data_Either_Left($err);
        $impArr = _cfn_arr($impv, $e);
        if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('imports', $e));
        $imports = [];
        foreach ($impArr as $i => $ij) {
            $io = _cfn_obj($ij, $e);
            if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('imports', _cfn_at_index($i, $e)));
            $iav = _cfn_get($io, 'annotation', $e);
            if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('imports', _cfn_at_index($i, $e)));
            $e2 = null;
            $iann = _cfn_decode_ann($ctx, $iav, $e2);
            if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('imports', _cfn_at_index($i, _cfn_at_key('annotation', $e2))));
            $imv = _cfn_get($io, 'moduleName', $e);
            if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('imports', _cfn_at_index($i, $e)));
            $imod = _cfn_mod_name($imv, $e2);
            if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('imports', _cfn_at_index($i, _cfn_at_key('moduleName', $e2))));
            $imports[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Import($iann, $imod);
        }

        $expv = _cfn_get($o, 'exports', $err);
        if ($err !== null) return new \Data\Either\Data_Either_Left($err);
        $exports = _cfn_str_array($expv, $e);
        if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('exports', $e));

        $rev = _cfn_get($o, 'reExports', $err);
        if ($err !== null) return new \Data\Either\Data_Either_Left($err);
        $reo = _cfn_obj($rev, $e);
        if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('reExports', $e));
        $reExports = [];
        foreach ($reo as $rm => $rids) {
            $arr = _cfn_str_array($rids, $e);
            if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('reExports', $e));
            $rmStr = (string) $rm;
            if ($rmStr !== '' && $rmStr[0] === "\x01") $rmStr = \substr($rmStr, 1);
            foreach ($arr as $rid) {
                $reExports[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ReExport($rmStr, $rid);
            }
        }

        $dataDecls = [];
        if (isset($o->dataDecls) && !_cfn_is_null($o->dataDecls)) {
            $ddArr = _cfn_arr($o->dataDecls, $e);
            if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('dataDecls', $e));
            foreach ($ddArr as $i => $ddj) {
                $ddo = _cfn_obj($ddj, $e);
                if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('dataDecls', _cfn_at_index($i, $e)));
                $dname = isset($ddo->name) && \is_string($ddo->name) ? $ddo->name : _cfn_get_str($ddo, 'typeName', $e);
                if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('dataDecls', _cfn_at_index($i, $e)));
                $vars = [];
                if (isset($ddo->vars) && !_cfn_is_null($ddo->vars)) {
                    $vars = _cfn_str_array($ddo->vars, $e);
                    if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('dataDecls', _cfn_at_index($i, _cfn_at_key('vars', $e))));
                } elseif (isset($ddo->typeVars) && !_cfn_is_null($ddo->typeVars)) {
                    $vars = _cfn_str_array($ddo->typeVars, $e);
                    if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('dataDecls', _cfn_at_index($i, _cfn_at_key('typeVars', $e))));
                }
                $ctv = _cfn_get($ddo, 'constructors', $e);
                if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('dataDecls', _cfn_at_index($i, $e)));
                $e2 = null;
                $ctArr = _cfn_arr($ctv, $e2);
                if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('dataDecls', _cfn_at_index($i, _cfn_at_key('constructors', $e2))));
                $ctors = [];
                foreach ($ctArr as $j => $cj) {
                    $co = _cfn_obj($cj, $e2);
                    if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('dataDecls', _cfn_at_index($i, _cfn_at_key('constructors', _cfn_at_index($j, $e2)))));
                    $cname = isset($co->name) && \is_string($co->name) ? $co->name : _cfn_get_str($co, 'constructorName', $e2);
                    if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('dataDecls', _cfn_at_index($i, _cfn_at_key('constructors', _cfn_at_index($j, $e2)))));
                    $fidsV = isset($co->fields) ? $co->fields : _cfn_get($co, 'fieldTypes', $e2);
                    if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('dataDecls', _cfn_at_index($i, _cfn_at_key('constructors', _cfn_at_index($j, $e2)))));
                    $fids = _cfn_int_array($fidsV, $e2);
                    if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('dataDecls', _cfn_at_index($i, _cfn_at_key('constructors', _cfn_at_index($j, $e2)))));
                    $fields = [];
                    foreach ($fids as $fid) {
                        if (!isset($tt[$fid])) return new \Data\Either\Data_Either_Left(_cfn_at_key('dataDecls', _cfn_at_index($i, _cfn_at_key('constructors', _cfn_at_index($j, _cfn_type_mismatch('ConstructorField'))))));
                        $fields[] = $tt[$fid];
                    }
                    $ctors[] = (object) ['name' => $cname, 'fields' => $fields];
                }
                $dataDecls[] = (object) ['name' => $dname, 'vars' => $vars, 'constructors' => $ctors];
            }
        }

        $classDecls = [];
        if (isset($o->classDecls) && !_cfn_is_null($o->classDecls)) {
            $cdArr = _cfn_arr($o->classDecls, $e);
            if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', $e));
            foreach ($cdArr as $i => $cdj) {
                $cdo = _cfn_obj($cdj, $e);
                if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, $e)));
                $cname = _cfn_get_str($cdo, 'name', $e);
                if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, $e)));
                $vars = [];
                if (isset($cdo->vars) && !_cfn_is_null($cdo->vars)) {
                    $vars = _cfn_str_array($cdo->vars, $e);
                    if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('vars', $e))));
                }
                $scv = _cfn_get($cdo, 'superclasses', $e);
                if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, $e)));
                $e2 = null;
                $scArr = _cfn_arr($scv, $e2);
                if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('superclasses', $e2))));
                $supers = [];
                foreach ($scArr as $j => $sj) {
                    $so = _cfn_obj($sj, $e2);
                    if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('superclasses', _cfn_at_index($j, $e2)))));
                    $fqnV = _cfn_get($so, 'fqn', $e2);
                    if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('superclasses', _cfn_at_index($j, $e2)))));
                    $fqn = _cfn_str_array($fqnV, $e2);
                    if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('superclasses', _cfn_at_index($j, _cfn_at_key('fqn', $e2))))));
                    $aV = _cfn_get($so, 'args', $e2);
                    if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('superclasses', _cfn_at_index($j, $e2)))));
                    $aIds = _cfn_int_array($aV, $e2);
                    if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('superclasses', _cfn_at_index($j, _cfn_at_key('args', $e2))))));
                    $cArgs = [];
                    foreach ($aIds as $aid) {
                        if (!isset($tt[$aid])) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('superclasses', _cfn_at_index($j, _cfn_type_mismatch('ConstraintArg'))))));
                        $cArgs[] = $tt[$aid];
                    }
                    $supers[] = new \Data\Tuple\Data_Tuple_Tuple($fqn, $cArgs);
                }
                $mv = _cfn_get($cdo, 'methods', $e);
                if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, $e)));
                $mArr = _cfn_arr($mv, $e2);
                if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('methods', $e2))));
                $methods = [];
                foreach ($mArr as $j => $mj) {
                    $mo = _cfn_obj($mj, $e2);
                    if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('methods', _cfn_at_index($j, $e2)))));
                    $mname = _cfn_get_str($mo, 'name', $e2);
                    if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('methods', _cfn_at_index($j, $e2)))));
                    $mtid = _cfn_get_int($mo, 'type', $e2);
                    if ($e2 !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('methods', _cfn_at_index($j, $e2)))));
                    if (!isset($tt[$mtid])) return new \Data\Either\Data_Either_Left(_cfn_at_key('classDecls', _cfn_at_index($i, _cfn_at_key('methods', _cfn_at_index($j, _cfn_type_mismatch('MethodType'))))));
                    $methods[] = new \Data\Tuple\Data_Tuple_Tuple($mname, $tt[$mtid]);
                }
                $classDecls[] = (object) ['name' => $cname, 'vars' => $vars, 'superclasses' => $supers, 'methods' => $methods];
            }
        }

        $dv = _cfn_get($o, 'decls', $err);
        if ($err !== null) return new \Data\Either\Data_Either_Left($err);
        $dArr = _cfn_arr($dv, $e);
        if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('decls', $e));
        $decls = [];
        $dn = \count($dArr);
        for ($i = 0; $i < $dn; $i++) {
            $b = _cfn_decode_bind($ctx, $dArr[$i], $e);
            if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('decls', _cfn_at_index($i, $e)));
            $decls[] = $b;
        }

        $fv = _cfn_get($o, 'foreign', $err);
        if ($err !== null) return new \Data\Either\Data_Either_Left($err);
        $foreignArr = _cfn_str_array($fv, $e);
        if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('foreign', $e));
        $foreignAnns = null;
        if (isset($o->foreignAnnotations) && !_cfn_is_null($o->foreignAnnotations)) {
            $foreignAnns = _cfn_obj($o->foreignAnnotations, $e);
            if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('foreignAnnotations', $e));
        }
        $nothing = $ctx->nothing;
        $ctx->modName = null;
        $foreignList = [];
        foreach ($foreignArr as $fid) {
            $ek = ($fid !== '' && ($fid[0] === "\0" || $fid[0] === "\x01")) ? "\x01" . $fid : $fid;
            if ($foreignAnns !== null && (isset($foreignAnns->$ek) || \property_exists($foreignAnns, $ek))) {
                $fann = _cfn_decode_ann($ctx, $foreignAnns->$ek, $e);
                if ($e !== null) return new \Data\Either\Data_Either_Left($e);
                $foreignList[] = new \Data\Tuple\Data_Tuple_Tuple($fid, $fann->type);
            } else {
                $foreignList[] = new \Data\Tuple\Data_Tuple_Tuple($fid, $nothing);
            }
        }
        $ctx->modName = $modName;
        $foreignMap = empty($foreignList)
            ? \Data\Map\Internal\Data_Map_Internal_Leaf::$instance
            : ($GLOBALS['Data_Map_Internal_fromFoldable'])($GLOBALS['Data_Ord_ordString'], $GLOBALS['Data_Foldable_foldableArray'], $foreignList);

        $cmv = _cfn_get($o, 'comments', $err);
        if ($err !== null) return new \Data\Either\Data_Either_Left($err);
        $cmArr = _cfn_arr($cmv, $e);
        if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('comments', $e));
        $comments = [];
        foreach ($cmArr as $i => $cj) {
            $co = _cfn_obj($cj, $e);
            if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('comments', _cfn_at_index($i, $e)));
            if (isset($co->LineComment) && \is_string($co->LineComment)) {
                $comments[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LineComment($co->LineComment);
            } elseif (isset($co->BlockComment) && \is_string($co->BlockComment)) {
                $comments[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BlockComment($co->BlockComment);
            } else {
                $s = _cfn_get_str($co, 'BlockComment', $e);
                if ($e !== null) return new \Data\Either\Data_Either_Left(_cfn_at_key('comments', _cfn_at_index($i, $e)));
                $comments[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BlockComment($s);
            }
        }

        $mod = (object) [
            'name' => $modName,
            'path' => $path,
            'span' => $span,
            'imports' => $imports,
            'exports' => $exports,
            'reExports' => $reExports,
            'dataDecls' => $dataDecls,
            'classDecls' => $classDecls,
            'decls' => $decls,
            'foreign' => $foreignMap,
            'comments' => $comments,
        ];
        $valRes = $validate($mod);
        if ($valRes instanceof \Data\Either\Data_Either_Left) {
            return $valRes;
        }
        return new \Data\Either\Data_Either_Right($mod);
    }

    // ------------------------------------------------------------------
    // Fast associative-array CoreFn decoder (used by Json/Text.php when
    // parsing directly from JSON text; falls back to _cfn_decode_module
    // on any malformed or non-standard shape for exact error parity).
    // ------------------------------------------------------------------
    function _cfn_arr_tt_dfs(array $ttJson, int $id, int $total, array &$res, array &$visiting, array &$tvCache): bool {
        if ($id < 0 || $id >= $total) return false;
        if ($res[$id] !== null) return true;
        if ($visiting[$id]) return false;
        $visiting[$id] = true;
        $j = $ttJson[$id];
        if (\is_string($j)) {
            $st = _cfn_tt_static_expr($j);
            if ($st === null) { $visiting[$id] = false; return false; }
            $res[$id] = $st;
            $visiting[$id] = false;
            return true;
        }
        if (!\is_array($j) || !isset($j['type']) || !\is_string($j['type'])) {
            $visiting[$id] = false; return false;
        }
        switch ($j['type']) {
            case 'Int': $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Int::$instance; break;
            case 'Number': $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Number::$instance; break;
            case 'String': $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_String::$instance; break;
            case 'Char': $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Char::$instance; break;
            case 'Boolean': $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Boolean::$instance; break;
            case 'Unit': $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Unit::$instance; break;
            case 'Any': $res[$id] = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Any::$instance; break;
            case 'TypeVar':
                if (!isset($j['name']) || !\is_string($j['name'])) { $visiting[$id] = false; return false; }
                $nm = $j['name'];
                $res[$id] = $tvCache[$nm] ?? ($tvCache[$nm] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_TypeVar($nm));
                break;
            case 'TypeLevelString':
                if (!isset($j['value']) || !\is_string($j['value'])) { $visiting[$id] = false; return false; }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_TypeLevelString($j['value']);
                break;
            case 'Adt':
                if (!isset($j['fqn'], $j['args']) || !\is_array($j['fqn']) || !\array_is_list($j['fqn']) || !\is_array($j['args']) || !\array_is_list($j['args'])) { $visiting[$id] = false; return false; }
                $fqn = $j['fqn'];
                foreach ($fqn as $s) if (!\is_string($s)) { $visiting[$id] = false; return false; }
                $vals = [];
                foreach ($j['args'] as $aid) {
                    if (!\is_int($aid) || $aid < 0 || $aid >= $total) { $visiting[$id] = false; return false; }
                    if ($res[$aid] === null && !_cfn_arr_tt_dfs($ttJson, $aid, $total, $res, $visiting, $tvCache)) { $visiting[$id] = false; return false; }
                    $vals[] = $res[$aid];
                }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ADT(\implode('.', $fqn), $fqn, $vals);
                break;
            case 'TypeApp':
                if (!isset($j['constructor'], $j['args']) || !\is_int($j['constructor']) || !\is_array($j['args']) || !\array_is_list($j['args'])) { $visiting[$id] = false; return false; }
                $cId = $j['constructor'];
                if ($cId < 0 || $cId >= $total || ($res[$cId] === null && !_cfn_arr_tt_dfs($ttJson, $cId, $total, $res, $visiting, $tvCache))) { $visiting[$id] = false; return false; }
                $vals = [];
                foreach ($j['args'] as $aid) {
                    if (!\is_int($aid) || $aid < 0 || $aid >= $total) { $visiting[$id] = false; return false; }
                    if ($res[$aid] === null && !_cfn_arr_tt_dfs($ttJson, $aid, $total, $res, $visiting, $tvCache)) { $visiting[$id] = false; return false; }
                    $vals[] = $res[$aid];
                }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_TypeApp($res[$cId], $vals);
                break;
            case 'Func':
                if (!isset($j['args'], $j['ret']) || !\is_array($j['args']) || !\array_is_list($j['args']) || !\is_int($j['ret'])) { $visiting[$id] = false; return false; }
                $vals = [];
                foreach ($j['args'] as $aid) {
                    if (!\is_int($aid) || $aid < 0 || $aid >= $total) { $visiting[$id] = false; return false; }
                    if ($res[$aid] === null && !_cfn_arr_tt_dfs($ttJson, $aid, $total, $res, $visiting, $tvCache)) { $visiting[$id] = false; return false; }
                    $vals[] = $res[$aid];
                }
                $retId = $j['ret'];
                if ($retId < 0 || $retId >= $total || ($res[$retId] === null && !_cfn_arr_tt_dfs($ttJson, $retId, $total, $res, $visiting, $tvCache))) { $visiting[$id] = false; return false; }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Func($vals, $res[$retId]);
                break;
            case 'Array':
                if (!isset($j['element']) || !\is_int($j['element'])) { $visiting[$id] = false; return false; }
                $elId = $j['element'];
                if ($elId < 0 || $elId >= $total || ($res[$elId] === null && !_cfn_arr_tt_dfs($ttJson, $elId, $total, $res, $visiting, $tvCache))) { $visiting[$id] = false; return false; }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Array($res[$elId]);
                break;
            case 'Record':
                if (!isset($j['row']) || !\is_int($j['row'])) { $visiting[$id] = false; return false; }
                $rId = $j['row'];
                if ($rId < 0 || $rId >= $total || ($res[$rId] === null && !_cfn_arr_tt_dfs($ttJson, $rId, $total, $res, $visiting, $tvCache))) { $visiting[$id] = false; return false; }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Record($res[$rId]);
                break;
            case 'Row':
                if (!isset($j['fields']) || !\is_array($j['fields']) || !\array_is_list($j['fields'])) { $visiting[$id] = false; return false; }
                $tuples = [];
                foreach ($j['fields'] as $fj) {
                    if (!\is_array($fj) || !isset($fj['label'], $fj['type']) || !\is_string($fj['label']) || !\is_int($fj['type'])) { $visiting[$id] = false; return false; }
                    $tid = $fj['type'];
                    if ($tid < 0 || $tid >= $total || ($res[$tid] === null && !_cfn_arr_tt_dfs($ttJson, $tid, $total, $res, $visiting, $tvCache))) { $visiting[$id] = false; return false; }
                    $tuples[] = new \Data\Tuple\Data_Tuple_Tuple($fj['label'], $res[$tid]);
                }
                if (!isset($j['tail'])) {
                    $tail = \Data\Maybe\Data_Maybe_Nothing::$instance;
                } elseif (\is_int($j['tail'])) {
                    $tailId = $j['tail'];
                    if ($tailId < 0 || $tailId >= $total || ($res[$tailId] === null && !_cfn_arr_tt_dfs($ttJson, $tailId, $total, $res, $visiting, $tvCache))) { $visiting[$id] = false; return false; }
                    $tail = new \Data\Maybe\Data_Maybe_Just($res[$tailId]);
                } else { $visiting[$id] = false; return false; }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Row($tuples, $tail);
                break;
            case 'ForAll':
                if (!isset($j['vars'], $j['body']) || !\is_array($j['vars']) || !\array_is_list($j['vars']) || !\is_int($j['body'])) { $visiting[$id] = false; return false; }
                foreach ($j['vars'] as $s) if (!\is_string($s)) { $visiting[$id] = false; return false; }
                $bId = $j['body'];
                if ($bId < 0 || $bId >= $total || ($res[$bId] === null && !_cfn_arr_tt_dfs($ttJson, $bId, $total, $res, $visiting, $tvCache))) { $visiting[$id] = false; return false; }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ForAll($j['vars'], $res[$bId]);
                break;
            case 'ConstrainedType':
                if (!isset($j['constraints'], $j['body']) || !\is_array($j['constraints']) || !\array_is_list($j['constraints']) || !\is_int($j['body'])) { $visiting[$id] = false; return false; }
                $consts = [];
                foreach ($j['constraints'] as $cj) {
                    if (!\is_array($cj) || !isset($cj['fqn'], $cj['args']) || !\is_array($cj['fqn']) || !\array_is_list($cj['fqn']) || !\is_array($cj['args']) || !\array_is_list($cj['args'])) { $visiting[$id] = false; return false; }
                    foreach ($cj['fqn'] as $s) if (!\is_string($s)) { $visiting[$id] = false; return false; }
                    $vals = [];
                    foreach ($cj['args'] as $aid) {
                        if (!\is_int($aid) || $aid < 0 || $aid >= $total) { $visiting[$id] = false; return false; }
                        if ($res[$aid] === null && !_cfn_arr_tt_dfs($ttJson, $aid, $total, $res, $visiting, $tvCache)) { $visiting[$id] = false; return false; }
                        $vals[] = $res[$aid];
                    }
                    $consts[] = new \Data\Tuple\Data_Tuple_Tuple($cj['fqn'], $vals);
                }
                $bId = $j['body'];
                if ($bId < 0 || $bId >= $total || ($res[$bId] === null && !_cfn_arr_tt_dfs($ttJson, $bId, $total, $res, $visiting, $tvCache))) { $visiting[$id] = false; return false; }
                $res[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ConstrainedType($consts, $res[$bId]);
                break;
            default:
                $visiting[$id] = false; return false;
        }
        $visiting[$id] = false;
        return true;
    }

    function _cfn_arr_ann(_CfnCtx $ctx, $v, int $usageRole, &$outOrigin = null): ?\stdClass {
        if (!\is_array($v)) return null;
        if ($v !== [] && \array_is_list($v)) return null;
        $hasMeta = isset($v['meta']);
        $hasBU = isset($v['bindingUsage']);
        $hasVU = isset($v['variableUse']);
        if (!$hasMeta && !$hasBU && !$hasVU) {
            if (!isset($v['type'])) return $ctx->plainAnnNone;
            $tv = $v['type'];
            if (!\is_int($tv)) return null;
            if ($tv >= 0 && $tv < $ctx->ttCount) {
                $ann = $ctx->plainAnn[$tv];
                if ($ann !== null) return $ann;
                $tj = $ctx->ttJust[$tv] ?? ($ctx->ttJust[$tv] = new \Data\Maybe\Data_Maybe_Just($ctx->tt[$tv]));
                return $ctx->plainAnn[$tv] = (object) [
                    'span' => $ctx->emptySpan, 'meta' => $ctx->nothing, 'type' => $tj, 'sourceUsage' => $ctx->nothing,
                ];
            }
            return $ctx->plainAnnNone;
        }
        if ($ctx->validateUsage) {
            if ($usageRole === 0 && ($hasBU || $hasVU)) return null;
            if ($usageRole === 1 && $hasVU) return null;
            if ($usageRole === 2 && $hasBU) return null;
        }
        $nothing = $ctx->nothing;
        $meta = $nothing;
        $metaKey = null;
        if ($hasMeta) {
            $mv = $v['meta'];
            if (!\is_array($mv) || !isset($mv['metaType']) || !\is_string($mv['metaType'])) return null;
            $mt = $mv['metaType'];
            if (isset($ctx->metaJust[$mt])) {
                $meta = $ctx->metaJust[$mt];
                $metaKey = $mt;
            } elseif ($mt === 'IsConstructor') {
                if (!isset($mv['constructorType'], $mv['identifiers']) || !\is_string($mv['constructorType']) || !\is_array($mv['identifiers']) || !\array_is_list($mv['identifiers'])) return null;
                if ($mv['constructorType'] === 'ProductType') $ct = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ProductType::$instance;
                elseif ($mv['constructorType'] === 'SumType') $ct = \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_SumType::$instance;
                else return null;
                foreach ($mv['identifiers'] as $id) if (!\is_string($id)) return null;
                $meta = new \Data\Maybe\Data_Maybe_Just(new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_IsConstructor($ct, $mv['identifiers']));
            } else return null;
        }
        $type_ = $nothing;
        $tidKey = -1;
        if (isset($v['type'])) {
            $tv = $v['type'];
            if (!\is_int($tv)) return null;
            if ($tv >= 0 && $tv < $ctx->ttCount) {
                $tidKey = $tv;
                $type_ = $ctx->ttJust[$tv] ?? ($ctx->ttJust[$tv] = new \Data\Maybe\Data_Maybe_Just($ctx->tt[$tv]));
            }
        }
        if (!$hasBU && !$hasVU) {
            if ($metaKey !== null) {
                $ck = $metaKey . ':' . $tidKey;
                return $ctx->metaPlainAnn[$ck] ?? ($ctx->metaPlainAnn[$ck] = (object) [
                    'span' => $ctx->emptySpan, 'meta' => $meta, 'type' => $type_, 'sourceUsage' => $nothing,
                ]);
            }
            return (object) ['span' => $ctx->emptySpan, 'meta' => $meta, 'type' => $type_, 'sourceUsage' => $nothing];
        }
        $moduleName = $ctx->modName;
        $sourceUsage = $nothing;
        if ($moduleName !== null) {
            $bu = $nothing;
            if ($hasBU) {
                $bo = $v['bindingUsage'];
                if (!\is_array($bo) || !isset($bo['bindingId']) || !\is_int($bo['bindingId']) || $bo['bindingId'] < 0 || $bo['bindingId'] > 2147483647) return null;
                $bid = $bo['bindingId'];
                if ($ctx->validateUsage) {
                    if (isset($ctx->seenBindings[$bid])) return null;
                    $ctx->seenBindings[$bid] = true;
                    $outOrigin = $bid;
                }
                $binding = (object) ['moduleName' => $moduleName, 'bindingId' => $bid];
                $maxUses = $nothing;
                if (isset($bo['maxUses'])) {
                    $muv = $bo['maxUses'];
                    if (!\is_int($muv) || $muv < 0) return null;
                    if ($muv <= 16) $maxUses = $ctx->justInts[$muv];
                    elseif ($muv <= 2147483647) $maxUses = new \Data\Maybe\Data_Maybe_Just($muv);
                }
                $esc = $nothing;
                if (isset($bo['hasEscapingUseContext'])) {
                    if (!\is_bool($bo['hasEscapingUseContext'])) return null;
                    $esc = $bo['hasEscapingUseContext'] ? $ctx->justTrue : $ctx->justFalse;
                }
                $bu = new \Data\Maybe\Data_Maybe_Just((object) ['binding' => $binding, 'maxUses' => $maxUses, 'hasEscapingUseContext' => $esc]);
            }
            $vu = $nothing;
            if ($hasVU) {
                $vo = $v['variableUse'];
                if (!\is_array($vo) || !isset($vo['bindingId']) || !\is_int($vo['bindingId']) || $vo['bindingId'] < 0 || $vo['bindingId'] > 2147483647) return null;
                $bid = $vo['bindingId'];
                $outOrigin = $bid;
                $binding = (object) ['moduleName' => $moduleName, 'bindingId' => $bid];
                $llu = $nothing;
                if (isset($vo['lastLocalUse'])) {
                    if ($vo['lastLocalUse'] !== true) return null;
                    $llu = $ctx->justTrue;
                }
                $vu = new \Data\Maybe\Data_Maybe_Just((object) ['binding' => $binding, 'lastLocalUse' => $llu]);
            }
            if ($bu !== $nothing || $vu !== $nothing) {
                $sourceUsage = new \Data\Maybe\Data_Maybe_Just((object) ['bindingUsage' => $bu, 'variableUse' => $vu]);
            }
        }
        return (object) ['span' => $ctx->emptySpan, 'meta' => $meta, 'type' => $type_, 'sourceUsage' => $sourceUsage];
    }

    function _cfn_arr_qual(_CfnCtx $ctx, $v) {
        if (!\is_array($v) || !isset($v['identifier']) || !\is_string($v['identifier'])) return null;
        $id = $v['identifier'];
        if (!isset($v['moduleName'])) {
            return $ctx->qualLocal[$id] ?? ($ctx->qualLocal[$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Qualified($ctx->nothing, $id));
        }
        $mv = $v['moduleName'];
        if (!\is_array($mv) || !\array_is_list($mv)) return null;
        $n = \count($mv);
        if ($n === 2 && \is_string($mv[0]) && \is_string($mv[1])) $mnStr = $mv[0] . '.' . $mv[1];
        elseif ($n === 3 && \is_string($mv[0]) && \is_string($mv[1]) && \is_string($mv[2])) $mnStr = $mv[0] . '.' . $mv[1] . '.' . $mv[2];
        elseif ($n === 1 && \is_string($mv[0])) $mnStr = $mv[0];
        else {
            foreach ($mv as $p) if (!\is_string($p)) return null;
            $mnStr = \implode('.', $mv);
        }
        if (isset($ctx->qualMod[$mnStr][$id])) return $ctx->qualMod[$mnStr][$id];
        $mn = $ctx->modJust[$mnStr] ?? ($ctx->modJust[$mnStr] = new \Data\Maybe\Data_Maybe_Just($mnStr));
        return $ctx->qualMod[$mnStr][$id] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Qualified($mn, $id);
    }

    function _cfn_arr_lit(_CfnCtx $ctx, bool $isExpr, $o, array &$undo) {
        if (!\is_array($o) || !isset($o['literalType']) || !\is_string($o['literalType']) || !\array_key_exists('value', $o)) return null;
        $val = $o['value'];
        switch ($o['literalType']) {
            case 'IntLiteral':
                if (!\is_int($val) || $val < -2147483648 || $val > 2147483647) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitInt($val);
            case 'NumberLiteral':
                if (\is_float($val)) $num = $val;
                elseif (\is_int($val)) $num = (float) $val;
                else return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitNumber($num);
            case 'StringLiteral':
                if (!\is_string($val)) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitString($val);
            case 'CharLiteral':
                if (!\is_string($val)) return null;
                $len = \strlen($val);
                if ($len === 1) return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitChar($val);
                if ($len > 1 && $len <= 3) {
                    $b0 = \ord($val[0]);
                    if (($len === 2 && ($b0 & 0xE0) === 0xC0) || ($len === 3 && ($b0 & 0xF0) === 0xE0)) {
                        return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitChar($val);
                    }
                }
                return null;
            case 'BooleanLiteral':
                if (!\is_bool($val)) return null;
                return $val ? $ctx->litTrue : $ctx->litFalse;
            case 'ArrayLiteral':
                if (!\is_array($val) || !\array_is_list($val)) return null;
                $out = [];
                foreach ($val as $item) {
                    $el = $isExpr ? _cfn_arr_expr($ctx, $item) : _cfn_arr_binder($ctx, $item, $undo);
                    if ($el === null) return null;
                    $out[] = $el;
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitArray($out);
            case 'ObjectLiteral':
                if (!\is_array($val) || !\array_is_list($val)) return null;
                $out = [];
                foreach ($val as $pair) {
                    if (!\is_array($pair) || !\array_is_list($pair) || \count($pair) !== 2 || !\is_string($pair[0])) return null;
                    $el = $isExpr ? _cfn_arr_expr($ctx, $pair[1]) : _cfn_arr_binder($ctx, $pair[1], $undo);
                    if ($el === null) return null;
                    $out[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Prop($pair[0], $el);
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitRecord($out);
            default: return null;
        }
    }

    function _cfn_arr_binder(_CfnCtx $ctx, $o, array &$undo) {
        if (!\is_array($o) || !isset($o['annotation'], $o['binderType']) || !\is_string($o['binderType'])) return null;
        switch ($o['binderType']) {
            case 'VarBinder':
                if (!isset($o['identifier']) || !\is_string($o['identifier'])) return null;
                $id = $o['identifier'];
                $origin = null;
                $ann = _cfn_arr_ann($ctx, $o['annotation'], 1, $origin);
                if ($ann === null) return null;
                if ($ctx->validateUsage) {
                    $undo[] = [$id, \array_key_exists($id, $ctx->scope), $ctx->scope[$id] ?? null];
                    $ctx->scope[$id] = $origin;
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderVar($ann, $id);
            case 'NullBinder':
                $ann = _cfn_arr_ann($ctx, $o['annotation'], 0);
                if ($ann === null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderNull($ann);
            case 'ConstructorBinder':
                $ann = _cfn_arr_ann($ctx, $o['annotation'], 0);
                if ($ann === null || !isset($o['typeName'], $o['binders']) || !\is_array($o['binders']) || !\array_is_list($o['binders'])) return null;
                $tyn = _cfn_arr_qual($ctx, $o['typeName']);
                $cv = $o['name'] ?? ($o['constructorName'] ?? null);
                $ctn = $cv !== null ? _cfn_arr_qual($ctx, $cv) : null;
                if ($tyn === null || $ctn === null) return null;
                $binders = [];
                foreach ($o['binders'] as $b) {
                    $bd = _cfn_arr_binder($ctx, $b, $undo);
                    if ($bd === null) return null;
                    $binders[] = $bd;
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderConstructor($ann, $tyn, $ctn, $binders);
            case 'LiteralBinder':
                $ann = _cfn_arr_ann($ctx, $o['annotation'], 0);
                if ($ann === null || !isset($o['literal'])) return null;
                $lObj = _cfn_arr_lit($ctx, false, $o['literal'], $undo);
                if ($lObj === null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderLit($ann, $lObj);
            case 'NamedBinder':
                if (!isset($o['identifier'], $o['binder']) || !\is_string($o['identifier'])) return null;
                $id = $o['identifier'];
                $origin = null;
                $ann = _cfn_arr_ann($ctx, $o['annotation'], 1, $origin);
                if ($ann === null) return null;
                if ($ctx->validateUsage) {
                    $undo[] = [$id, \array_key_exists($id, $ctx->scope), $ctx->scope[$id] ?? null];
                    $ctx->scope[$id] = $origin;
                }
                $sub = _cfn_arr_binder($ctx, $o['binder'], $undo);
                if ($sub === null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderNamed($ann, $id, $sub);
            default: return null;
        }
    }

    function _cfn_arr_expr(_CfnCtx $ctx, $v) {
        if (!\is_array($v) || !isset($v['type'], $v['annotation']) || !\is_string($v['type'])) return null;
        switch ($v['type']) {
            case 'Var':
                if (!isset($v['value'])) return null;
                $vuBid = null;
                $av = $v['annotation'];
                if (\is_array($av) && !isset($av['meta']) && !isset($av['bindingUsage']) && !isset($av['variableUse']) && isset($av['type']) && \is_int($av['type']) && isset($ctx->plainAnn[$av['type']])) {
                    $ann = $ctx->plainAnn[$av['type']];
                } else {
                    $ann = _cfn_arr_ann($ctx, $av, 2, $vuBid);
                    if ($ann === null) return null;
                }
                $q = _cfn_arr_qual($ctx, $v['value']);
                if ($q === null) return null;
                if ($vuBid !== null && $ctx->validateUsage) {
                    if ($q->value0 !== $ctx->nothing) return null;
                    if (($ctx->scope[$q->value1] ?? null) !== $vuBid) return null;
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprVar($ann, $q);
            case 'App':
                $av = $v['annotation'];
                if (\is_array($av) && !isset($av['meta']) && !isset($av['bindingUsage']) && !isset($av['variableUse']) && isset($av['type']) && \is_int($av['type']) && isset($ctx->plainAnn[$av['type']])) {
                    $ann = $ctx->plainAnn[$av['type']];
                } else {
                    $ann = _cfn_arr_ann($ctx, $av, 0);
                    if ($ann === null) return null;
                }
                if (!isset($v['abstraction'], $v['argument'])) return null;
                $fn = _cfn_arr_expr($ctx, $v['abstraction']);
                if ($fn === null) return null;
                $arg = _cfn_arr_expr($ctx, $v['argument']);
                if ($arg === null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprApp($ann, $fn, $arg);
            case 'TypeApp':
                $av = $v['annotation'];
                if (\is_array($av) && !isset($av['meta']) && !isset($av['bindingUsage']) && !isset($av['variableUse']) && isset($av['type']) && \is_int($av['type']) && isset($ctx->plainAnn[$av['type']])) {
                    $ann = $ctx->plainAnn[$av['type']];
                } else {
                    $ann = _cfn_arr_ann($ctx, $av, 0);
                    if ($ann === null) return null;
                }
                if (!isset($v['expression'], $v['typeArgument']) || !\is_int($v['typeArgument'])) return null;
                $tid = $v['typeArgument'];
                if ($tid < 0 || $tid >= $ctx->ttCount) return null;
                $ex = _cfn_arr_expr($ctx, $v['expression']);
                if ($ex === null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprTypeApp($ann, $ex, $ctx->tt[$tid]);
            case 'Abs':
                if (!isset($v['argument'], $v['body']) || !\is_string($v['argument'])) return null;
                $argName = $v['argument'];
                $origin = null;
                $ann = _cfn_arr_ann($ctx, $v['annotation'], 1, $origin);
                if ($ann === null) return null;
                if ($ctx->validateUsage) {
                    $had = \array_key_exists($argName, $ctx->scope);
                    $prev = $ctx->scope[$argName] ?? null;
                    $ctx->scope[$argName] = $origin;
                    $body = _cfn_arr_expr($ctx, $v['body']);
                    if ($had) $ctx->scope[$argName] = $prev; else unset($ctx->scope[$argName]);
                } else {
                    $body = _cfn_arr_expr($ctx, $v['body']);
                }
                if ($body === null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprAbs($ann, $argName, $body);
            case 'Literal':
                $ann = _cfn_arr_ann($ctx, $v['annotation'], 0);
                if ($ann === null || !isset($v['value'])) return null;
                $dummy = [];
                $lit = _cfn_arr_lit($ctx, true, $v['value'], $dummy);
                if ($lit === null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprLit($ann, $lit);
            case 'Accessor':
                $ann = _cfn_arr_ann($ctx, $v['annotation'], 0);
                if ($ann === null || !isset($v['expression'], $v['fieldName']) || !\is_string($v['fieldName'])) return null;
                $ex = _cfn_arr_expr($ctx, $v['expression']);
                if ($ex === null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprAccessor($ann, $ex, $v['fieldName']);
            case 'Case':
                $ann = _cfn_arr_ann($ctx, $v['annotation'], 0);
                if ($ann === null || !isset($v['caseExpressions'], $v['caseAlternatives']) || !\is_array($v['caseExpressions']) || !\array_is_list($v['caseExpressions']) || !\is_array($v['caseAlternatives']) || !\array_is_list($v['caseAlternatives'])) return null;
                $cs = [];
                foreach ($v['caseExpressions'] as $ce) {
                    $e = _cfn_arr_expr($ctx, $ce);
                    if ($e === null) return null;
                    $cs[] = $e;
                }
                $cas = [];
                foreach ($v['caseAlternatives'] as $ao) {
                    if (!\is_array($ao) || !isset($ao['binders'], $ao['isGuarded']) || !\is_array($ao['binders']) || !\array_is_list($ao['binders']) || !\is_bool($ao['isGuarded'])) return null;
                    $undo = [];
                    $binders = [];
                    foreach ($ao['binders'] as $b) {
                        $bd = _cfn_arr_binder($ctx, $b, $undo);
                        if ($bd === null) {
                            for ($ui = \count($undo) - 1; $ui >= 0; $ui--) {
                                $u = $undo[$ui];
                                if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]);
                            }
                            return null;
                        }
                        $binders[] = $bd;
                    }
                    if ($ao['isGuarded']) {
                        if (!isset($ao['expressions']) || !\is_array($ao['expressions']) || !\array_is_list($ao['expressions'])) {
                            for ($ui = \count($undo) - 1; $ui >= 0; $ui--) {
                                $u = $undo[$ui];
                                if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]);
                            }
                            return null;
                        }
                        $guards = [];
                        foreach ($ao['expressions'] as $go) {
                            if (!\is_array($go) || !isset($go['guard'], $go['expression'])) {
                                for ($ui = \count($undo) - 1; $ui >= 0; $ui--) {
                                    $u = $undo[$ui];
                                    if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]);
                                }
                                return null;
                            }
                            $ge = _cfn_arr_expr($ctx, $go['guard']);
                            $be = $ge !== null ? _cfn_arr_expr($ctx, $go['expression']) : null;
                            if ($be === null) {
                                for ($ui = \count($undo) - 1; $ui >= 0; $ui--) {
                                    $u = $undo[$ui];
                                    if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]);
                                }
                                return null;
                            }
                            $guards[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Guard($ge, $be);
                        }
                        $resObj = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Guarded($guards);
                    } else {
                        if (!isset($ao['expression'])) {
                            for ($ui = \count($undo) - 1; $ui >= 0; $ui--) {
                                $u = $undo[$ui];
                                if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]);
                            }
                            return null;
                        }
                        $re = _cfn_arr_expr($ctx, $ao['expression']);
                        if ($re === null) {
                            for ($ui = \count($undo) - 1; $ui >= 0; $ui--) {
                                $u = $undo[$ui];
                                if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]);
                            }
                            return null;
                        }
                        $resObj = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Unconditional($re);
                    }
                    for ($ui = \count($undo) - 1; $ui >= 0; $ui--) {
                        $u = $undo[$ui];
                        if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]);
                    }
                    $cas[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_CaseAlternative($binders, $resObj);
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprCase($ann, $cs, $cas);
            case 'Let':
                $ann = _cfn_arr_ann($ctx, $v['annotation'], 0);
                if ($ann === null || !isset($v['binds'], $v['expression']) || !\is_array($v['binds']) || !\array_is_list($v['binds'])) return null;
                $undo = [];
                $bs = [];
                foreach ($v['binds'] as $bo) {
                    if (!\is_array($bo) || !isset($bo['bindType']) || !\is_string($bo['bindType'])) {
                        for ($ui = \count($undo) - 1; $ui >= 0; $ui--) { $u = $undo[$ui]; if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]); }
                        return null;
                    }
                    if ($bo['bindType'] === 'NonRec') {
                        if (!isset($bo['annotation'], $bo['identifier'], $bo['expression']) || !\is_string($bo['identifier'])) {
                            for ($ui = \count($undo) - 1; $ui >= 0; $ui--) { $u = $undo[$ui]; if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]); }
                            return null;
                        }
                        $be = _cfn_arr_expr($ctx, $bo['expression']);
                        $origin = null;
                        $bann = $be !== null ? _cfn_arr_ann($ctx, $bo['annotation'], 1, $origin) : null;
                        if ($bann === null) {
                            for ($ui = \count($undo) - 1; $ui >= 0; $ui--) { $u = $undo[$ui]; if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]); }
                            return null;
                        }
                        $id = $bo['identifier'];
                        if ($ctx->validateUsage) {
                            $undo[] = [$id, \array_key_exists($id, $ctx->scope), $ctx->scope[$id] ?? null];
                            $ctx->scope[$id] = $origin;
                        }
                        $bs[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_NonRec(
                            new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Binding($bann, $id, $be)
                        );
                    } elseif ($bo['bindType'] === 'Rec') {
                        if (!isset($bo['binds']) || !\is_array($bo['binds']) || !\array_is_list($bo['binds'])) {
                            for ($ui = \count($undo) - 1; $ui >= 0; $ui--) { $u = $undo[$ui]; if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]); }
                            return null;
                        }
                        $anns = []; $ids = [];
                        foreach ($bo['binds'] as $rb) {
                            if (!\is_array($rb) || !isset($rb['annotation'], $rb['identifier'], $rb['expression']) || !\is_string($rb['identifier'])) {
                                for ($ui = \count($undo) - 1; $ui >= 0; $ui--) { $u = $undo[$ui]; if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]); }
                                return null;
                            }
                            $id = $rb['identifier'];
                            $origin = null;
                            $bann = _cfn_arr_ann($ctx, $rb['annotation'], 1, $origin);
                            if ($bann === null) {
                                for ($ui = \count($undo) - 1; $ui >= 0; $ui--) { $u = $undo[$ui]; if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]); }
                                return null;
                            }
                            if ($ctx->validateUsage) {
                                $undo[] = [$id, \array_key_exists($id, $ctx->scope), $ctx->scope[$id] ?? null];
                                $ctx->scope[$id] = $origin;
                            }
                            $anns[] = $bann; $ids[] = $id;
                        }
                        $out = [];
                        foreach ($bo['binds'] as $ri => $rb) {
                            $be = _cfn_arr_expr($ctx, $rb['expression']);
                            if ($be === null) {
                                for ($ui = \count($undo) - 1; $ui >= 0; $ui--) { $u = $undo[$ui]; if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]); }
                                return null;
                            }
                            $out[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Binding($anns[$ri], $ids[$ri], $be);
                        }
                        $bs[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Rec($out);
                    } else {
                        for ($ui = \count($undo) - 1; $ui >= 0; $ui--) { $u = $undo[$ui]; if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]); }
                        return null;
                    }
                }
                $ex = _cfn_arr_expr($ctx, $v['expression']);
                for ($ui = \count($undo) - 1; $ui >= 0; $ui--) { $u = $undo[$ui]; if ($u[1]) $ctx->scope[$u[0]] = $u[2]; else unset($ctx->scope[$u[0]]); }
                if ($ex === null) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprLet($ann, $bs, $ex);
            case 'ObjectUpdate':
                $ann = _cfn_arr_ann($ctx, $v['annotation'], 0);
                if ($ann === null || !isset($v['expression'], $v['updates']) || !\is_array($v['updates']) || !\array_is_list($v['updates'])) return null;
                $ex = _cfn_arr_expr($ctx, $v['expression']);
                if ($ex === null) return null;
                $us = [];
                foreach ($v['updates'] as $pair) {
                    if (!\is_array($pair) || !\array_is_list($pair) || \count($pair) !== 2 || !\is_string($pair[0])) return null;
                    $ue = _cfn_arr_expr($ctx, $pair[1]);
                    if ($ue === null) return null;
                    $us[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Prop($pair[0], $ue);
                }
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprUpdate($ann, $ex, $us);
            case 'Constructor':
                $ann = _cfn_arr_ann($ctx, $v['annotation'], 0);
                if ($ann === null || !isset($v['typeName']) || !\is_string($v['typeName'])) return null;
                $con = $v['name'] ?? ($v['constructorName'] ?? null);
                $fv = $v['fields'] ?? ($v['fieldNames'] ?? null);
                if (!\is_string($con) || !\is_array($fv) || !\array_is_list($fv)) return null;
                foreach ($fv as $f) if (!\is_string($f)) return null;
                return new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprConstructor($ann, $v['typeName'], $con, $fv);
            default: return null;
        }
    }

    function _cfn_parse_module_text_fast($validate, string $text) {
        $gcWas = \gc_enabled();
        if ($gcWas) {
            \gc_disable();
        }
        try {
            $o = \json_decode($text, true);
            if (\json_last_error() !== JSON_ERROR_NONE) {
                return new \Data\Either\Data_Either_Left(\json_last_error_msg());
            }
            if (!\is_array($o) || ($o !== [] && \array_is_list($o))) return null;
            if (!isset($o['moduleName'], $o['modulePath'], $o['sourceSpan'], $o['imports'], $o['exports'], $o['reExports'], $o['decls'], $o['foreign'], $o['comments'])) return null;
            if (!\is_array($o['moduleName']) || !\array_is_list($o['moduleName']) || !\is_string($o['modulePath'])) return null;
            foreach ($o['moduleName'] as $p) if (!\is_string($p)) return null;
            $modName = \implode('.', $o['moduleName']);
            $tt = [];
            if (isset($o['typeTable'])) {
                $ttArr = $o['typeTable'];
                if (!\is_array($ttArr) || !\array_is_list($ttArr)) return null;
                $total = \count($ttArr);
                if ($total > 0) {
                    $res = \array_fill(0, $total, null);
                    $vis = \array_fill(0, $total, false);
                    $tvCache = [];
                    for ($i = 0; $i < $total; $i++) {
                        if ($res[$i] === null && !_cfn_arr_tt_dfs($ttArr, $i, $total, $res, $vis, $tvCache)) return null;
                    }
                    $tt = $res;
                }
            }
            $stdValidate = isset($GLOBALS['PureScript_Backend_Optimizer_CoreFn_Usage_validateSourceUsageModule'])
                && $validate === $GLOBALS['PureScript_Backend_Optimizer_CoreFn_Usage_validateSourceUsageModule'];
            $ctx = new _CfnCtx($modName, $tt, $stdValidate);
            $path = $o['modulePath'];
            $sp = $o['sourceSpan'];
            if (!\is_array($sp) || !isset($sp['start'], $sp['end']) || !\is_array($sp['start']) || !\is_array($sp['end'])
                || \count($sp['start']) !== 2 || \count($sp['end']) !== 2
                || !\is_int($sp['start'][0]) || !\is_int($sp['start'][1]) || !\is_int($sp['end'][0]) || !\is_int($sp['end'][1])) return null;
            $span = (object) [
                'path' => $path,
                'start' => (object) ['line' => $sp['start'][0], 'column' => $sp['start'][1]],
                'end' => (object) ['line' => $sp['end'][0], 'column' => $sp['end'][1]],
            ];
            if (!\is_array($o['imports']) || !\array_is_list($o['imports'])) return null;
            $imports = [];
            foreach ($o['imports'] as $ij) {
                if (!\is_array($ij) || !isset($ij['annotation'], $ij['moduleName']) || !\is_array($ij['moduleName']) || !\array_is_list($ij['moduleName'])) return null;
                $iann = _cfn_arr_ann($ctx, $ij['annotation'], 0);
                if ($iann === null) return null;
                foreach ($ij['moduleName'] as $p) if (!\is_string($p)) return null;
                $imports[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Import($iann, \implode('.', $ij['moduleName']));
            }
            if (!\is_array($o['exports']) || !\array_is_list($o['exports'])) return null;
            foreach ($o['exports'] as $ex) if (!\is_string($ex)) return null;
            if (!\is_array($o['reExports'])) return null;
            if ($o['reExports'] === [] && \strpos($text, '"reExports":{}') === false && \strpos($text, '"reExports": {}') === false) return null;
            if ($o['reExports'] !== [] && \array_is_list($o['reExports'])) return null;
            $reExports = [];
            foreach ($o['reExports'] as $rm => $rids) {
                if (!\is_array($rids) || !\array_is_list($rids)) return null;
                $rmStr = (string) $rm;
                if ($rmStr !== '' && $rmStr[0] === "\x01") $rmStr = \substr($rmStr, 1);
                foreach ($rids as $rid) {
                    if (!\is_string($rid)) return null;
                    $reExports[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ReExport($rmStr, $rid);
                }
            }
            $dataDecls = [];
            if (isset($o['dataDecls'])) {
                if (!\is_array($o['dataDecls']) || !\array_is_list($o['dataDecls'])) return null;
                foreach ($o['dataDecls'] as $ddo) {
                    if (!\is_array($ddo) || !isset($ddo['constructors']) || !\is_array($ddo['constructors']) || !\array_is_list($ddo['constructors'])) return null;
                    $dname = $ddo['name'] ?? ($ddo['typeName'] ?? null);
                    if (!\is_string($dname)) return null;
                    $vars = $ddo['vars'] ?? ($ddo['typeVars'] ?? []);
                    if (!\is_array($vars) || !\array_is_list($vars)) return null;
                    foreach ($vars as $vs) if (!\is_string($vs)) return null;
                    $ctors = [];
                    foreach ($ddo['constructors'] as $co) {
                        if (!\is_array($co)) return null;
                        $cname = $co['name'] ?? ($co['constructorName'] ?? null);
                        $fids = $co['fields'] ?? ($co['fieldTypes'] ?? null);
                        if (!\is_string($cname) || !\is_array($fids) || !\array_is_list($fids)) return null;
                        $fields = [];
                        foreach ($fids as $fid) {
                            if (!\is_int($fid) || !isset($tt[$fid])) return null;
                            $fields[] = $tt[$fid];
                        }
                        $ctors[] = (object) ['name' => $cname, 'fields' => $fields];
                    }
                    $dataDecls[] = (object) ['name' => $dname, 'vars' => $vars, 'constructors' => $ctors];
                }
            }
            $classDecls = [];
            if (isset($o['classDecls'])) {
                if (!\is_array($o['classDecls']) || !\array_is_list($o['classDecls'])) return null;
                foreach ($o['classDecls'] as $cdo) {
                    if (!\is_array($cdo) || !isset($cdo['name'], $cdo['superclasses'], $cdo['methods']) || !\is_string($cdo['name'])
                        || !\is_array($cdo['superclasses']) || !\array_is_list($cdo['superclasses'])
                        || !\is_array($cdo['methods']) || !\array_is_list($cdo['methods'])) return null;
                    $vars = $cdo['vars'] ?? [];
                    if (!\is_array($vars) || !\array_is_list($vars)) return null;
                    foreach ($vars as $vs) if (!\is_string($vs)) return null;
                    $supers = [];
                    foreach ($cdo['superclasses'] as $so) {
                        if (!\is_array($so) || !isset($so['fqn'], $so['args']) || !\is_array($so['fqn']) || !\array_is_list($so['fqn']) || !\is_array($so['args']) || !\array_is_list($so['args'])) return null;
                        foreach ($so['fqn'] as $s) if (!\is_string($s)) return null;
                        $cArgs = [];
                        foreach ($so['args'] as $aid) {
                            if (!\is_int($aid) || !isset($tt[$aid])) return null;
                            $cArgs[] = $tt[$aid];
                        }
                        $supers[] = new \Data\Tuple\Data_Tuple_Tuple($so['fqn'], $cArgs);
                    }
                    $methods = [];
                    foreach ($cdo['methods'] as $mo) {
                        if (!\is_array($mo) || !isset($mo['name'], $mo['type']) || !\is_string($mo['name']) || !\is_int($mo['type']) || !isset($tt[$mo['type']])) return null;
                        $methods[] = new \Data\Tuple\Data_Tuple_Tuple($mo['name'], $tt[$mo['type']]);
                    }
                    $classDecls[] = (object) ['name' => $cdo['name'], 'vars' => $vars, 'superclasses' => $supers, 'methods' => $methods];
                }
            }
            if (!\is_array($o['decls']) || !\array_is_list($o['decls'])) return null;
            $decls = [];
            foreach ($o['decls'] as $bo) {
                if (!\is_array($bo) || !isset($bo['bindType']) || !\is_string($bo['bindType'])) return null;
                if ($bo['bindType'] === 'NonRec') {
                    if (!isset($bo['annotation'], $bo['identifier'], $bo['expression']) || !\is_string($bo['identifier'])) return null;
                    $bann = _cfn_arr_ann($ctx, $bo['annotation'], 0);
                    if ($bann === null) return null;
                    $ctx->scope = [];
                    $be = _cfn_arr_expr($ctx, $bo['expression']);
                    if ($be === null) return null;
                    $decls[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_NonRec(
                        new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Binding($bann, $bo['identifier'], $be)
                    );
                } elseif ($bo['bindType'] === 'Rec') {
                    if (!isset($bo['binds']) || !\is_array($bo['binds']) || !\array_is_list($bo['binds'])) return null;
                    $out = [];
                    foreach ($bo['binds'] as $rb) {
                        if (!\is_array($rb) || !isset($rb['annotation'], $rb['identifier'], $rb['expression']) || !\is_string($rb['identifier'])) return null;
                        $bann = _cfn_arr_ann($ctx, $rb['annotation'], 0);
                        if ($bann === null) return null;
                        $ctx->scope = [];
                        $be = _cfn_arr_expr($ctx, $rb['expression']);
                        if ($be === null) return null;
                        $out[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Binding($bann, $rb['identifier'], $be);
                    }
                    $decls[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Rec($out);
                } else return null;
            }
            if (!\is_array($o['foreign']) || !\array_is_list($o['foreign'])) return null;
            $foreignAnns = null;
            if (isset($o['foreignAnnotations'])) {
                if (!\is_array($o['foreignAnnotations']) || ($o['foreignAnnotations'] !== [] && \array_is_list($o['foreignAnnotations']))) return null;
                $foreignAnns = $o['foreignAnnotations'];
            }
            $ctx->modName = null;
            $foreignList = [];
            foreach ($o['foreign'] as $fid) {
                if (!\is_string($fid)) return null;
                $ek = ($fid !== '' && ($fid[0] === "\0" || $fid[0] === "\x01")) ? "\x01" . $fid : $fid;
                if ($foreignAnns !== null && \array_key_exists($ek, $foreignAnns)) {
                    $fann = _cfn_arr_ann($ctx, $foreignAnns[$ek], 0);
                    if ($fann === null) return null;
                    $foreignList[] = new \Data\Tuple\Data_Tuple_Tuple($fid, $fann->type);
                } else {
                    $foreignList[] = new \Data\Tuple\Data_Tuple_Tuple($fid, $ctx->nothing);
                }
            }
            $ctx->modName = $modName;
            $foreignMap = empty($foreignList)
                ? \Data\Map\Internal\Data_Map_Internal_Leaf::$instance
                : ($GLOBALS['Data_Map_Internal_fromFoldable'])($GLOBALS['Data_Ord_ordString'], $GLOBALS['Data_Foldable_foldableArray'], $foreignList);
            if (!\is_array($o['comments']) || !\array_is_list($o['comments'])) return null;
            $comments = [];
            foreach ($o['comments'] as $co) {
                if (!\is_array($co)) return null;
                if (isset($co['LineComment']) && \is_string($co['LineComment'])) {
                    $comments[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LineComment($co['LineComment']);
                } elseif (isset($co['BlockComment']) && \is_string($co['BlockComment'])) {
                    $comments[] = new \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BlockComment($co['BlockComment']);
                } else return null;
            }
            $mod = (object) [
                'name' => $modName,
                'path' => $path,
                'span' => $span,
                'imports' => $imports,
                'exports' => $o['exports'],
                'reExports' => $reExports,
                'dataDecls' => $dataDecls,
                'classDecls' => $classDecls,
                'decls' => $decls,
                'foreign' => $foreignMap,
                'comments' => $comments,
            ];
            if (!$stdValidate) {
                $valRes = $validate($mod);
                if ($valRes instanceof \Data\Either\Data_Either_Left) {
                    return null;
                }
            }
            return new \Data\Either\Data_Either_Right($mod);
        } finally {
            if ($gcWas) {
                \gc_enable();
            }
        }
    }
}

$isNonNegativeInteger = function ($value) {
    if (\is_int($value)) {
        return $value >= 0;
    }
    if (\is_float($value)) {
        return \is_finite($value) && \floor($value) === $value && $value >= 0;
    }
    return false;
};

$decodeTypeTableImpl = function ($fallback, $typeTableJson) {
    $err = null;
    $tt = _cfn_decode_type_table($typeTableJson, $err);
    if ($err !== null) {
        return new \Data\Either\Data_Either_Left($err);
    }
    return new \Data\Either\Data_Either_Right($tt);
};

$decodeArrayImpl = function ($fallback, $decoder, $arr) {
    $out = [];
    $n = \count($arr);
    for ($i = 0; $i < $n; $i++) {
        $res = $decoder($arr[$i]);
        if ($res instanceof \Data\Either\Data_Either_Left) {
            return new \Data\Either\Data_Either_Left(
                new \Data\Argonaut\Decode\Error\Data_Argonaut_Decode_Error_AtIndex($i, $res->value0)
            );
        }
        $out[] = $res->value0;
    }
    return new \Data\Either\Data_Either_Right($out);
};

$decodeAnnWithUsageImpl = function ($fallback, $moduleName, $typeTable, $path, $json) {
    $err = null;
    $ctx = new _CfnCtx($moduleName, $typeTable);
    $ann = _cfn_decode_ann($ctx, $json, $err);
    if ($err !== null) {
        return new \Data\Either\Data_Either_Left($err);
    }
    return new \Data\Either\Data_Either_Right($ann);
};

$decodeModuleImpl = function ($fallback, $validate, $json) {
    return _cfn_decode_module($validate, $json);
};

$exports['isNonNegativeInteger'] = $isNonNegativeInteger;
$exports['decodeTypeTableImpl'] = $decodeTypeTableImpl;
$exports['decodeArrayImpl'] = $decodeArrayImpl;
$exports['decodeAnnWithUsageImpl'] = $decodeAnnWithUsageImpl;
$exports['decodeModuleImpl'] = $decodeModuleImpl;
return $exports;
