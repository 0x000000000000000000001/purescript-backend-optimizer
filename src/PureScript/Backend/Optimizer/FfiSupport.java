package ffi.PureScript.Backend.Optimizer;

import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.List;

public final class FfiSupportFfi {
    public static String hashString(String str) {
        int hash = 5381;
        int i = str.length();
        while (i > 0) {
            hash = (hash * 33) ^ str.charAt(--i);
        }
        return Long.toString(Integer.toUnsignedLong(hash));
    }

    public static String hashStringWithSuffix(String str, String suffix) {
        return hashString(str + suffix);
    }

    public static Object newStringBuilderImpl() {
        return new StringBuilder();
    }

    public static Object newCompactBuilderImpl() {
        return new StringBuilder();
    }

    public static Object pushStringBuilderImpl(Object builder, String chunk) {
        ((StringBuilder) builder).append(chunk);
        return builder;
    }

    public static String finishStringBuilderImpl(Object builder) {
        return ((StringBuilder) builder).toString();
    }

    public static String finishCompactSpecKeyImpl(Object builder) {
        String raw = ((StringBuilder) builder).toString();
        if (raw.length() <= 192) {
            return raw;
        }
        return "#k_" + hashString(raw) + "_" + hashString(raw + "#2") + "_" + hashString(raw + "#3");
    }

    public static Object compareStringImpl(Object lt, Object eq, Object gt, String x, String y) {
        int cmp = x.compareTo(y);
        return cmp < 0 ? lt : (cmp > 0 ? gt : eq);
    }

    public static Object compareIntImpl(Object lt, Object eq, Object gt, int x, int y) {
        return x < y ? lt : (x > y ? gt : eq);
    }

    public static Object findFfiFileImpl(
        String extension,
        Object[] extraSpagoDirs,
        Object mbFfiDir,
        String modNameStr,
        Object mbModulePath
    ) {
        if (mbModulePath instanceof String modulePath && !modulePath.isEmpty()) {
            String ffiPath = modulePath.endsWith(".purs")
                ? modulePath.substring(0, modulePath.length() - 5) + extension
                : modulePath + extension;
            if (Files.exists(Paths.get(ffiPath))) {
                return ffiPath;
            }
        }

        Path rootDir = Paths.get("").toAbsolutePath();
        List<Path> scanDirs = new ArrayList<>();
        List<Path> spagoRoots = new ArrayList<>();
        spagoRoots.add(rootDir.resolve(".spago"));
        spagoRoots.add(rootDir.resolve("spago.d"));
        if (extraSpagoDirs != null) {
            for (Object d : extraSpagoDirs) {
                if (d instanceof String s && !s.isEmpty()) {
                    spagoRoots.add(rootDir.resolve(s));
                }
            }
        }

        for (Path spagoDir : spagoRoots) {
            if (!Files.isDirectory(spagoDir)) continue;
            try (DirectoryStream<Path> pkgs = Files.newDirectoryStream(spagoDir)) {
                for (Path pkgDir : pkgs) {
                    if (!Files.isDirectory(pkgDir)) continue;
                    boolean hasVersion = false;
                    try (DirectoryStream<Path> subs = Files.newDirectoryStream(pkgDir)) {
                        for (Path sub : subs) {
                            String name = sub.getFileName().toString();
                            if (name.startsWith("v") && Files.isDirectory(sub)) {
                                scanDirs.add(sub);
                                hasVersion = true;
                            }
                        }
                    } catch (Exception ignored) {}
                    if (!hasVersion) {
                        scanDirs.add(pkgDir);
                    }
                }
            } catch (Exception ignored) {}
        }

        if (mbFfiDir instanceof String ffiDir && !ffiDir.isEmpty()) {
            scanDirs.add(rootDir.resolve(ffiDir).normalize());
        }
        scanDirs.add(rootDir);

        String[] segments = modNameStr.split("\\.");
        for (Path dir : scanDirs) {
            Path relPath = Paths.get("", segments);
            Path[] candidates = new Path[] {
                dir.resolve("src").resolve(relPath.toString() + extension),
                dir.resolve(relPath.toString() + extension),
                dir.resolve("src").resolve(modNameStr + extension),
                dir.resolve(modNameStr + extension)
            };
            for (Path candidate : candidates) {
                if (Files.exists(candidate)) {
                    return candidate.toString();
                }
            }
        }
        return null;
    }
}
