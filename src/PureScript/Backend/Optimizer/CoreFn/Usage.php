<?php
// Native PHP source-usage validator matching PureScript.Backend.Optimizer.CoreFn.Usage.

if (!\function_exists(__NAMESPACE__ . '\\_phpurs_validate_usage_module')) {
    function _phpurs_usage_err(string $msg) {
        return new \Data\Either\Data_Either_Left(
            new \Data\Argonaut\Decode\Error\Data_Argonaut_Decode_Error_TypeMismatch($msg)
        );
    }

    function _phpurs_usage_plain($ann) {
        $su = $ann->sourceUsage;
        if ($su instanceof \Data\Maybe\Data_Maybe_Nothing) {
            return null;
        }
        $info = $su->value0;
        if (!($info->bindingUsage instanceof \Data\Maybe\Data_Maybe_Nothing)
            || !($info->variableUse instanceof \Data\Maybe\Data_Maybe_Nothing)) {
            return _phpurs_usage_err('source usage facts on a nonlocal annotation');
        }
        return null;
    }

    function _phpurs_usage_register(string $moduleName, array $scope, $ann, string $ident, array &$seen, &$err): array {
        $su = $ann->sourceUsage;
        if ($su instanceof \Data\Maybe\Data_Maybe_Nothing) {
            $scope[$ident] = null;
            return $scope;
        }
        $info = $su->value0;
        if (!($info->variableUse instanceof \Data\Maybe\Data_Maybe_Nothing)) {
            $err = _phpurs_usage_err('variableUse on a binding annotation');
            return $scope;
        }
        if ($info->bindingUsage instanceof \Data\Maybe\Data_Maybe_Just) {
            $origin = $info->bindingUsage->value0->binding;
            if ($origin->moduleName !== $moduleName) {
                $err = _phpurs_usage_err('source binding from another module');
                return $scope;
            }
            $bid = $origin->bindingId;
            if (isset($seen[$bid])) {
                $err = _phpurs_usage_err('duplicate source bindingId');
                return $scope;
            }
            $seen[$bid] = true;
            $scope[$ident] = $origin;
            return $scope;
        }
        $scope[$ident] = null;
        return $scope;
    }

    function _phpurs_usage_literal_expr(string $moduleName, array $scope, $lit, array &$seen) {
        if ($lit instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitArray) {
            foreach ($lit->value0 as $el) {
                $err = _phpurs_usage_expr($moduleName, $scope, $el, $seen);
                if ($err !== null) {
                    return $err;
                }
            }
        } elseif ($lit instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitRecord) {
            foreach ($lit->value0 as $prop) {
                $err = _phpurs_usage_expr($moduleName, $scope, $prop->value1, $seen);
                if ($err !== null) {
                    return $err;
                }
            }
        }
        return null;
    }

    function _phpurs_usage_binder(string $moduleName, array $scope, $binder, array &$seen, &$err): array {
        if ($binder instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderNull) {
            $err = _phpurs_usage_plain($binder->value0);
            return $scope;
        }
        if ($binder instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderVar) {
            return _phpurs_usage_register($moduleName, $scope, $binder->value0, $binder->value1, $seen, $err);
        }
        if ($binder instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderNamed) {
            $scope = _phpurs_usage_register($moduleName, $scope, $binder->value0, $binder->value1, $seen, $err);
            if ($err !== null) {
                return $scope;
            }
            return _phpurs_usage_binder($moduleName, $scope, $binder->value2, $seen, $err);
        }
        if ($binder instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderConstructor) {
            $err = _phpurs_usage_plain($binder->value0);
            if ($err !== null) {
                return $scope;
            }
            foreach ($binder->value3 as $sub) {
                $scope = _phpurs_usage_binder($moduleName, $scope, $sub, $seen, $err);
                if ($err !== null) {
                    return $scope;
                }
            }
            return $scope;
        }
        if ($binder instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderLit) {
            $err = _phpurs_usage_plain($binder->value0);
            if ($err !== null) {
                return $scope;
            }
            $lit = $binder->value1;
            if ($lit instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitArray) {
                foreach ($lit->value0 as $sub) {
                    $scope = _phpurs_usage_binder($moduleName, $scope, $sub, $seen, $err);
                    if ($err !== null) {
                        return $scope;
                    }
                }
            } elseif ($lit instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitRecord) {
                foreach ($lit->value0 as $prop) {
                    $scope = _phpurs_usage_binder($moduleName, $scope, $prop->value1, $seen, $err);
                    if ($err !== null) {
                        return $scope;
                    }
                }
            }
            return $scope;
        }
        return $scope;
    }

    function _phpurs_usage_binds(string $moduleName, array $scope, array $group, array &$seen, &$err): array {
        foreach ($group as $bind) {
            if ($bind instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_NonRec) {
                $b = $bind->value0;
                $err = _phpurs_usage_expr($moduleName, $scope, $b->value2, $seen);
                if ($err !== null) {
                    return $scope;
                }
                $scope = _phpurs_usage_register($moduleName, $scope, $b->value0, $b->value1, $seen, $err);
                if ($err !== null) {
                    return $scope;
                }
            } elseif ($bind instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Rec) {
                foreach ($bind->value0 as $b) {
                    $scope = _phpurs_usage_register($moduleName, $scope, $b->value0, $b->value1, $seen, $err);
                    if ($err !== null) {
                        return $scope;
                    }
                }
                foreach ($bind->value0 as $b) {
                    $err = _phpurs_usage_expr($moduleName, $scope, $b->value2, $seen);
                    if ($err !== null) {
                        return $scope;
                    }
                }
            }
        }
        return $scope;
    }

    function _phpurs_usage_expr(string $moduleName, array $scope, $expr, array &$seen) {
        if ($expr instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprVar) {
            $su = $expr->value0->sourceUsage;
            if ($su instanceof \Data\Maybe\Data_Maybe_Nothing) {
                return null;
            }
            $info = $su->value0;
            if (!($info->bindingUsage instanceof \Data\Maybe\Data_Maybe_Nothing)) {
                return _phpurs_usage_err('bindingUsage on a variable occurrence');
            }
            if ($info->variableUse instanceof \Data\Maybe\Data_Maybe_Just) {
                $q = $expr->value1;
                $target = null;
                if ($q->value0 instanceof \Data\Maybe\Data_Maybe_Nothing) {
                    $id = $q->value1;
                    if (isset($scope[$id])) {
                        $target = $scope[$id];
                    }
                }
                $want = $info->variableUse->value0->binding;
                if ($target === null || $target->bindingId !== $want->bindingId || $target->moduleName !== $want->moduleName) {
                    return _phpurs_usage_err('variableUse outside its lexical binding');
                }
            }
            return null;
        }
        if ($expr instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprApp) {
            $err = _phpurs_usage_plain($expr->value0);
            if ($err !== null) {
                return $err;
            }
            $err = _phpurs_usage_expr($moduleName, $scope, $expr->value1, $seen);
            if ($err !== null) {
                return $err;
            }
            return _phpurs_usage_expr($moduleName, $scope, $expr->value2, $seen);
        }
        if ($expr instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprTypeApp) {
            $err = _phpurs_usage_plain($expr->value0);
            if ($err !== null) {
                return $err;
            }
            return _phpurs_usage_expr($moduleName, $scope, $expr->value1, $seen);
        }
        if ($expr instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprAbs) {
            $err = null;
            $scope2 = _phpurs_usage_register($moduleName, $scope, $expr->value0, $expr->value1, $seen, $err);
            if ($err !== null) {
                return $err;
            }
            return _phpurs_usage_expr($moduleName, $scope2, $expr->value2, $seen);
        }
        if ($expr instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprLit) {
            $err = _phpurs_usage_plain($expr->value0);
            if ($err !== null) {
                return $err;
            }
            return _phpurs_usage_literal_expr($moduleName, $scope, $expr->value1, $seen);
        }
        if ($expr instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprConstructor) {
            return _phpurs_usage_plain($expr->value0);
        }
        if ($expr instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprAccessor) {
            $err = _phpurs_usage_plain($expr->value0);
            if ($err !== null) {
                return $err;
            }
            return _phpurs_usage_expr($moduleName, $scope, $expr->value1, $seen);
        }
        if ($expr instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprUpdate) {
            $err = _phpurs_usage_plain($expr->value0);
            if ($err !== null) {
                return $err;
            }
            $err = _phpurs_usage_expr($moduleName, $scope, $expr->value1, $seen);
            if ($err !== null) {
                return $err;
            }
            foreach ($expr->value2 as $prop) {
                $err = _phpurs_usage_expr($moduleName, $scope, $prop->value1, $seen);
                if ($err !== null) {
                    return $err;
                }
            }
            return null;
        }
        if ($expr instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprCase) {
            $err = _phpurs_usage_plain($expr->value0);
            if ($err !== null) {
                return $err;
            }
            foreach ($expr->value1 as $val) {
                $err = _phpurs_usage_expr($moduleName, $scope, $val, $seen);
                if ($err !== null) {
                    return $err;
                }
            }
            foreach ($expr->value2 as $alt) {
                $scope2 = $scope;
                $err = null;
                foreach ($alt->value0 as $pat) {
                    $scope2 = _phpurs_usage_binder($moduleName, $scope2, $pat, $seen, $err);
                    if ($err !== null) {
                        return $err;
                    }
                }
                $res = $alt->value1;
                if ($res instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Unconditional) {
                    $err = _phpurs_usage_expr($moduleName, $scope2, $res->value0, $seen);
                    if ($err !== null) {
                        return $err;
                    }
                } elseif ($res instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Guarded) {
                    foreach ($res->value0 as $g) {
                        $err = _phpurs_usage_expr($moduleName, $scope2, $g->value0, $seen);
                        if ($err !== null) {
                            return $err;
                        }
                        $err = _phpurs_usage_expr($moduleName, $scope2, $g->value1, $seen);
                        if ($err !== null) {
                            return $err;
                        }
                    }
                }
            }
            return null;
        }
        if ($expr instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprLet) {
            $err = _phpurs_usage_plain($expr->value0);
            if ($err !== null) {
                return $err;
            }
            $err = null;
            $scope2 = _phpurs_usage_binds($moduleName, $scope, $expr->value1, $seen, $err);
            if ($err !== null) {
                return $err;
            }
            return _phpurs_usage_expr($moduleName, $scope2, $expr->value2, $seen);
        }
        return null;
    }

    function _phpurs_validate_usage_module($mod) {
        $seen = [];
        $moduleName = $mod->name;
        foreach ($mod->imports as $imp) {
            $err = _phpurs_usage_plain($imp->value0);
            if ($err !== null) {
                return $err;
            }
        }
        foreach ($mod->decls as $bind) {
            if ($bind instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_NonRec) {
                $b = $bind->value0;
                $err = _phpurs_usage_plain($b->value0);
                if ($err !== null) {
                    return $err;
                }
                $err = _phpurs_usage_expr($moduleName, [], $b->value2, $seen);
                if ($err !== null) {
                    return $err;
                }
            } elseif ($bind instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Rec) {
                foreach ($bind->value0 as $b) {
                    $err = _phpurs_usage_plain($b->value0);
                    if ($err !== null) {
                        return $err;
                    }
                    $err = _phpurs_usage_expr($moduleName, [], $b->value2, $seen);
                    if ($err !== null) {
                        return $err;
                    }
                }
            }
        }
        return new \Data\Either\Data_Either_Right($GLOBALS['Data_Unit_unit'] ?? 1);
    }
}

$validateSourceUsageModuleImpl = function ($fallback, $mod) {
    return _phpurs_validate_usage_module($mod);
};

$exports['validateSourceUsageModuleImpl'] = $validateSourceUsageModuleImpl;
return $exports;
