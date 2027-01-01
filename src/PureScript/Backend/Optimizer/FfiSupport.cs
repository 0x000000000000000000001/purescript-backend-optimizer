#nullable enable
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace PureScript.Backend.Optimizer.FfiSupport;

public static class FFI
{
    public static string HashString(string str)
    {
        uint hash = 5381u;
        for (int i = str.Length - 1; i >= 0; i--)
        {
            hash = unchecked((hash * 33u) ^ (uint)str[i]);
        }
        return hash.ToString();
    }

    public static string HashStringWithSuffix(string str, string suffix) =>
        HashString(str + suffix);

    public static object NewStringBuilderImpl() => new StringBuilder();

    public static object NewCompactBuilderImpl() => new StringBuilder();

    public static object PushStringBuilderImpl(object builder, string chunk)
    {
        ((StringBuilder)builder).Append(chunk);
        return builder;
    }

    public static string FinishStringBuilderImpl(object builder) =>
        ((StringBuilder)builder).ToString();

    public static string FinishCompactSpecKeyImpl(object builder)
    {
        string raw = ((StringBuilder)builder).ToString();
        if (raw.Length <= 192) return raw;
        return "#k_" + HashString(raw) + "_" + HashString(raw + "#2") + "_" + HashString(raw + "#3");
    }

    public static object CompareStringImpl(object lt, object eq, object gt, string x, string y)
    {
        int cmp = string.CompareOrdinal(x, y);
        return cmp < 0 ? lt : cmp > 0 ? gt : eq;
    }

    public static object CompareIntImpl(object lt, object eq, object gt, int x, int y) =>
        x < y ? lt : x > y ? gt : eq;

    public static object? FindFfiFileImpl(
        string extension,
        string[] extraSpagoDirs,
        object? mbFfiDir,
        string modNameStr,
        object? mbModulePath)
    {
        if (mbModulePath is string modPath && modPath.Length > 0)
        {
            string candidate = modPath.EndsWith(".purs", StringComparison.Ordinal)
                ? modPath.Substring(0, modPath.Length - 5) + extension
                : modPath + extension;
            if (File.Exists(candidate)) return candidate;
        }

        string rootDir = Directory.GetCurrentDirectory();
        var scanDirs = new List<string>();
        var spagoRoots = new List<string>
        {
            Path.Combine(rootDir, ".spago"),
            Path.Combine(rootDir, "spago.d"),
        };
        foreach (string d in extraSpagoDirs)
        {
            spagoRoots.Add(Path.Combine(rootDir, d));
        }

        foreach (string spagoRoot in spagoRoots)
        {
            if (!Directory.Exists(spagoRoot)) continue;
            foreach (string pkgDir in Directory.GetDirectories(spagoRoot))
            {
                bool hasVersion = false;
                foreach (string sub in Directory.GetDirectories(pkgDir))
                {
                    if (Path.GetFileName(sub).StartsWith("v", StringComparison.Ordinal))
                    {
                        scanDirs.Add(sub);
                        hasVersion = true;
                    }
                }
                if (!hasVersion) scanDirs.Add(pkgDir);
            }
        }

        if (mbFfiDir is string ffiDir && ffiDir.Length > 0)
        {
            scanDirs.Add(Path.GetFullPath(Path.Combine(rootDir, ffiDir)));
        }
        scanDirs.Add(rootDir);

        string[] parts = modNameStr.Split('.');
        string relPath = Path.Combine(parts) + extension;
        foreach (string dir in scanDirs)
        {
            string p1 = Path.Combine(dir, "src", relPath);
            if (File.Exists(p1)) return p1;
            string p2 = Path.Combine(dir, relPath);
            if (File.Exists(p2)) return p2;
            string p3 = Path.Combine(dir, "src", modNameStr + extension);
            if (File.Exists(p3)) return p3;
            string p4 = Path.Combine(dir, modNameStr + extension);
            if (File.Exists(p4)) return p4;
        }

        return null;
    }
}
