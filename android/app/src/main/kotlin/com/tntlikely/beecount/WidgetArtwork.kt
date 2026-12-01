package com.tntlikely.beecount

import android.app.LocaleManager
import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.LocaleList
import android.widget.RemoteViews
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.util.Locale

/** The image paths in a manifest all belong to the same ledger snapshot. */
internal data class WidgetArtwork(val light: String?, val dark: String?, val fallback: String?) {
    companion object {
        fun resolve(manifest: String?, legacyPath: String?, locales: List<Locale>): WidgetArtwork {
            val legacy = WidgetArtwork(null, null, legacyPath)
            if (manifest == null) return legacy
            val json = try {
                JSONObject(manifest)
            } catch (_: JSONException) {
                return legacy
            }
            val preference = json.opt("locale") as? String ?: return legacy
            val theme = json.opt("theme") as? String ?: return legacy
            val images = json.optJSONObject("images") ?: return legacy
            val fallback = json.opt("fallback") as? String ?: return legacy
            val locale = if (preference == "system") systemLocale(locales) else preference
            fun path(appearance: String): String? {
                val variant = if (theme == "system") appearance else theme
                return images.opt("$locale.$variant") as? String
            }
            return WidgetArtwork(path("light"), path("dark"), fallback)
        }

        private fun systemLocale(locales: List<Locale>): String {
            for (locale in locales) {
                when (locale.language) {
                    "en", "ko", "ru" -> return locale.language
                    "zh" -> {
                        val traditional = locale.script == "Hant" ||
                            (locale.script != "Hans" && locale.country in setOf("TW", "HK", "MO"))
                        return if (traditional) "zh-TW" else "zh"
                    }
                }
            }
            return "en"
        }
    }
}

@Suppress("DEPRECATION")
private fun Context.widgetLocales(): List<Locale> {
    if (Build.VERSION.SDK_INT < 24) return listOf(resources.configuration.locale)
    fun locales(list: LocaleList) = List(list.size()) { list[it] }
    if (Build.VERSION.SDK_INT >= 33) {
        val manager = getSystemService(LocaleManager::class.java)
        if (manager != null) return locales(manager.applicationLocales) + locales(manager.systemLocales)
    }
    // Resources may reorder the list to match an Android strings.xml. The images
    // support every Flutter locale, including languages without native resources.
    return locales(LocaleList.getDefault())
}

private fun readArtworkBitmap(path: String?): Bitmap? {
    if (path.isNullOrEmpty()) return null
    val bytes = try {
        File(path).readBytes()
    } catch (_: IOException) {
        return null
    }
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    return BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
}

/**
 * 注意：这里**不能**用 `setImageViewIcon` / `setIcon(id, "setImageIcon", light, dark)`。
 *
 * 后者生成的是 `NightModeReflectionAction`（parcel tag=30），小米 HyperOS 的
 * launcher（`hyos_spawner` 的 Rust RemoteViews 解析器）不认识这个 tag：
 *
 *     [RV_DESER] NightModeReflectionAction read_from_parcel failed: BAD_VALUE
 *     [RV_DESER] read_actions_from_parcel failed: BAD_VALUE
 *     [RV_DESER] RemoteViews::read_from_parcel FAILED (top-level)
 *
 * 反序列化失败会让**整份 RemoteViews 被丢弃**，卡片停在初始空布局，表现为
 * 「小组件全透明、App 侧无任何异常、updateAppWidget 返回成功」——极难排查。
 * `setImageViewBitmap` 走的是最老的 BitmapReflectionAction，任何 launcher 都支持。
 *
 * 代价：只能按当前深色/浅色模式选一张图，用户切主题后要等下一次 update 才纠正。
 */
internal fun RemoteViews.setWidgetArtwork(context: Context, data: SharedPreferences, imageKey: String) {
    val artwork = WidgetArtwork.resolve(
        data.getString("$imageKey.appearance.v1", null), data.getString(imageKey, null), context.widgetLocales()
    )
    val fallback by lazy {
        readArtworkBitmap(artwork.fallback)
            ?: BitmapFactory.decodeResource(context.resources, R.mipmap.ic_launcher)
    }
    fun bitmap(path: String?) = if (path == artwork.fallback) fallback else readArtworkBitmap(path) ?: fallback

    val light = bitmap(artwork.light)
    val dark = if (artwork.light == artwork.dark) light else bitmap(artwork.dark)
    val night = (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
        Configuration.UI_MODE_NIGHT_YES
    if (Build.VERSION.SDK_INT >= 31) {
        // v31 起深色布局复用同一个 ID，直接按当前模式选一张。
        setImageViewBitmap(R.id.widget_image, if (night) dark else light)
    } else {
        // 更早的版本深色布局把 ImageView 换成另一个 ID，两个都设，inflate 时只会命中其一。
        setImageViewBitmap(R.id.widget_image, light)
        setImageViewBitmap(R.id.widget_image_dark, dark)
    }
}

/** LOCALE_CHANGED is delivered even when BeeCount has no running activity. */
class WidgetLocaleReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_LOCALE_CHANGED) return
        val manager = AppWidgetManager.getInstance(context)
        for (provider in manager.installedProviders) {
            if (provider.provider.packageName != context.packageName) continue
            val ids = manager.getAppWidgetIds(provider.provider)
            if (ids.isEmpty()) continue
            context.sendBroadcast(Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).apply {
                component = provider.provider
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
            })
        }
    }
}
