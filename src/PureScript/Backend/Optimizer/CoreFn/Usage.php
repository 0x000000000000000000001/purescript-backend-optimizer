<?php
// Native PHP source-usage validator matching PureScript.Backend.Optimizer.CoreFn.Usage.

if (!\function_exists(__NAMESPACE__ . '\\_phpurs_validate_usage_module')) {
    function _phpurs_usage_err(string $msg) {
        return new \Data\Either\Data_Either_Left(
            new \Data\Argonaut\Decode\Error\Data_Argonaut_Decode_Error_TypeMismatch($msg)
        );
    }

    function _phpurs_usage_plain($ann, $nothing) {
        $su = $ann->sourceUsage;
        if ($su === $nothing) {
            return null;
        }
        $info = $su->value0;
        if ($info->bindingUsage !== $nothing || $info->variableUse !== $nothing) {
            return _phpurs_usage_err('source usage facts on a nonlocal annotation');
        }
        return null;
    }

    function _phpurs_usage_register(
        string $moduleName,
        array &$scope,
        array &$undo,
        $ann,
        string $ident,
        array &$seen,
        $nothing
    ) {
        $su = $ann->sourceUsage;
        if ($su === $nothing) {
            $undo[] = [$ident, \array_key_exists($ident, $scope), $scope[$ident] ?? null];
            $scope[$ident] = null;
            return null;
        }
        $info = $su->value0;
        if ($info->variableUse !== $nothing) {
            return _phpurs_usage_err('variableUse on a binding annotation');
        }
        if ($info->bindingUsage !== $nothing) {
            $origin = $info->bindingUsage->value0->binding;
            if ($origin->moduleName !== $moduleName) {
                return _phpurs_usage_err('source binding from another module');
            }
            $bid = $origin->bindingId;
            if (isset($seen[$bid])) {
                return _phpurs_usage_err('duplicate source bindingId');
            }
            $seen[$bid] = true;
            $undo[] = [$ident, \array_key_exists($ident, $scope), $scope[$ident] ?? null];
            $scope[$ident] = $origin;
            return null;
        }
        $undo[] = [$ident, \array_key_exists($ident, $scope), $scope[$ident] ?? null];
        $scope[$ident] = null;
        return null;
    }

    function _phpurs_usage_restore(array &$scope, array $undo, int $mark): void {
        for ($i = \count($undo) - 1; $i >= $mark; $i--) {
            $u = $undo[$i];
            if ($u[1]) {
                $scope[$u[0]] = $u[2];
            } else {
                unset($scope[$u[0]]);
            }
        }
    }

    function _phpurs_usage_binder(
        string $moduleName,
        array &$scope,
        array &$undo,
        $binder,
        array &$seen,
        $nothing
    ) {
        switch ($binder::class) {
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderNull::class:
                return _phpurs_usage_plain($binder->value0, $nothing);
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderVar::class:
                return _phpurs_usage_register($moduleName, $scope, $undo, $binder->value0, $binder->value1, $seen, $nothing);
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderNamed::class:
                $err = _phpurs_usage_register($moduleName, $scope, $undo, $binder->value0, $binder->value1, $seen, $nothing);
                if ($err !== null) {
                    return $err;
                }
                return _phpurs_usage_binder($moduleName, $scope, $undo, $binder->value2, $seen, $nothing);
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderConstructor::class:
                $err = _phpurs_usage_plain($binder->value0, $nothing);
                if ($err !== null) {
                    return $err;
                }
                foreach ($binder->value3 as $sub) {
                    $err = _phpurs_usage_binder($moduleName, $scope, $undo, $sub, $seen, $nothing);
                    if ($err !== null) {
                        return $err;
                    }
                }
                return null;
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_BinderLit::class:
                $err = _phpurs_usage_plain($binder->value0, $nothing);
                if ($err !== null) {
                    return $err;
                }
                $lit = $binder->value1;
                if ($lit instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitArray) {
                    foreach ($lit->value0 as $sub) {
                        $err = _phpurs_usage_binder($moduleName, $scope, $undo, $sub, $seen, $nothing);
                        if ($err !== null) {
                            return $err;
                        }
                    }
                } elseif ($lit instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitRecord) {
                    foreach ($lit->value0 as $prop) {
                        $err = _phpurs_usage_binder($moduleName, $scope, $undo, $prop->value1, $seen, $nothing);
                        if ($err !== null) {
                            return $err;
                        }
                    }
                }
                return null;
        }
        return null;
    }

    function _phpurs_usage_expr(string $moduleName, array &$scope, $expr, array &$seen, $nothing) {
        switch ($expr::class) {
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprVar::class:
                $su = $expr->value0->sourceUsage;
                if ($su === $nothing) {
                    return null;
                }
                $info = $su->value0;
                if ($info->bindingUsage !== $nothing) {
                    return _phpurs_usage_err('bindingUsage on a variable occurrence');
                }
                if ($info->variableUse !== $nothing) {
                    $q = $expr->value1;
                    $target = null;
                    if ($q->value0 === $nothing) {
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
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprApp::class:
                $err = _phpurs_usage_plain($expr->value0, $nothing);
                if ($err !== null) {
                    return $err;
                }
                $err = _phpurs_usage_expr($moduleName, $scope, $expr->value1, $seen, $nothing);
                if ($err !== null) {
                    return $err;
                }
                return _phpurs_usage_expr($moduleName, $scope, $expr->value2, $seen, $nothing);
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprTypeApp::class:
                $err = _phpurs_usage_plain($expr->value0, $nothing);
                if ($err !== null) {
                    return $err;
                }
                return _phpurs_usage_expr($moduleName, $scope, $expr->value1, $seen, $nothing);
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprAbs::class:
                $undo = [];
                $err = _phpurs_usage_register($moduleName, $scope, $undo, $expr->value0, $expr->value1, $seen, $nothing);
                if ($err !== null) {
                    _phpurs_usage_restore($scope, $undo, 0);
                    return $err;
                }
                $err = _phpurs_usage_expr($moduleName, $scope, $expr->value2, $seen, $nothing);
                _phpurs_usage_restore($scope, $undo, 0);
                return $err;
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprLit::class:
                $err = _phpurs_usage_plain($expr->value0, $nothing);
                if ($err !== null) {
                    return $err;
                }
                $lit = $expr->value1;
                if ($lit instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitArray) {
                    foreach ($lit->value0 as $el) {
                        $err = _phpurs_usage_expr($moduleName, $scope, $el, $seen, $nothing);
                        if ($err !== null) {
                            return $err;
                        }
                    }
                } elseif ($lit instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_LitRecord) {
                    foreach ($lit->value0 as $prop) {
                        $err = _phpurs_usage_expr($moduleName, $scope, $prop->value1, $seen, $nothing);
                        if ($err !== null) {
                            return $err;
                        }
                    }
                }
                return null;
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprConstructor::class:
                return _phpurs_usage_plain($expr->value0, $nothing);
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprAccessor::class:
                $err = _phpurs_usage_plain($expr->value0, $nothing);
                if ($err !== null) {
                    return $err;
                }
                return _phpurs_usage_expr($moduleName, $scope, $expr->value1, $seen, $nothing);
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprUpdate::class:
                $err = _phpurs_usage_plain($expr->value0, $nothing);
                if ($err !== null) {
                    return $err;
                }
                $err = _phpurs_usage_expr($moduleName, $scope, $expr->value1, $seen, $nothing);
                if ($err !== null) {
                    return $err;
                }
                foreach ($expr->value2 as $prop) {
                    $err = _phpurs_usage_expr($moduleName, $scope, $prop->value1, $seen, $nothing);
                    if ($err !== null) {
                        return $err;
                    }
                }
                return null;
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprCase::class:
                $err = _phpurs_usage_plain($expr->value0, $nothing);
                if ($err !== null) {
                    return $err;
                }
                foreach ($expr->value1 as $val) {
                    $err = _phpurs_usage_expr($moduleName, $scope, $val, $seen, $nothing);
                    if ($err !== null) {
                        return $err;
                    }
                }
                foreach ($expr->value2 as $alt) {
                    $undo = [];
                    foreach ($alt->value0 as $pat) {
                        $err = _phpurs_usage_binder($moduleName, $scope, $undo, $pat, $seen, $nothing);
                        if ($err !== null) {
                            _phpurs_usage_restore($scope, $undo, 0);
                            return $err;
                        }
                    }
                    $res = $alt->value1;
                    if ($res instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Unconditional) {
                        $err = _phpurs_usage_expr($moduleName, $scope, $res->value0, $seen, $nothing);
                        if ($err !== null) {
                            _phpurs_usage_restore($scope, $undo, 0);
                            return $err;
                        }
                    } elseif ($res instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Guarded) {
                        foreach ($res->value0 as $g) {
                            $err = _phpurs_usage_expr($moduleName, $scope, $g->value0, $seen, $nothing);
                            if ($err !== null) {
                                _phpurs_usage_restore($scope, $undo, 0);
                                return $err;
                            }
                            $err = _phpurs_usage_expr($moduleName, $scope, $g->value1, $seen, $nothing);
                            if ($err !== null) {
                                _phpurs_usage_restore($scope, $undo, 0);
                                return $err;
                            }
                        }
                    }
                    _phpurs_usage_restore($scope, $undo, 0);
                }
                return null;
            case \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_ExprLet::class:
                $err = _phpurs_usage_plain($expr->value0, $nothing);
                if ($err !== null) {
                    return $err;
                }
                $undo = [];
                foreach ($expr->value1 as $bind) {
                    if ($bind instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_NonRec) {
                        $b = $bind->value0;
                        $err = _phpurs_usage_expr($moduleName, $scope, $b->value2, $seen, $nothing);
                        if ($err !== null) {
                            _phpurs_usage_restore($scope, $undo, 0);
                            return $err;
                        }
                        $err = _phpurs_usage_register($moduleName, $scope, $undo, $b->value0, $b->value1, $seen, $nothing);
                        if ($err !== null) {
                            _phpurs_usage_restore($scope, $undo, 0);
                            return $err;
                        }
                    } elseif ($bind instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Rec) {
                        foreach ($bind->value0 as $b) {
                            $err = _phpurs_usage_register($moduleName, $scope, $undo, $b->value0, $b->value1, $seen, $nothing);
                            if ($err !== null) {
                                _phpurs_usage_restore($scope, $undo, 0);
                                return $err;
                            }
                        }
                        foreach ($bind->value0 as $b) {
                            $err = _phpurs_usage_expr($moduleName, $scope, $b->value2, $seen, $nothing);
                            if ($err !== null) {
                                _phpurs_usage_restore($scope, $undo, 0);
                                return $err;
                            }
                        }
                    }
                }
                $err = _phpurs_usage_expr($moduleName, $scope, $expr->value2, $seen, $nothing);
                _phpurs_usage_restore($scope, $undo, 0);
                return $err;
        }
        return null;
    }

    function _phpurs_validate_usage_module($mod) {
        $nothing = \Data\Maybe\Data_Maybe_Nothing::$instance;
        $seen = [];
        $moduleName = $mod->name;
        foreach ($mod->imports as $imp) {
            $err = _phpurs_usage_plain($imp->value0, $nothing);
            if ($err !== null) {
                return $err;
            }
        }
        foreach ($mod->decls as $bind) {
            if ($bind instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_NonRec) {
                $b = $bind->value0;
                $err = _phpurs_usage_plain($b->value0, $nothing);
                if ($err !== null) {
                    return $err;
                }
                $scope = [];
                $err = _phpurs_usage_expr($moduleName, $scope, $b->value2, $seen, $nothing);
                if ($err !== null) {
                    return $err;
                }
            } elseif ($bind instanceof \PureScript\Backend\Optimizer\CoreFn\PureScript_Backend_Optimizer_CoreFn_Rec) {
                foreach ($bind->value0 as $b) {
                    $err = _phpurs_usage_plain($b->value0, $nothing);
                    if ($err !== null) {
                        return $err;
                    }
                    $scope = [];
                    $err = _phpurs_usage_expr($moduleName, $scope, $b->value2, $seen, $nothing);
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
