allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    // Pin all Android plugin subprojects to the locally installed SDK 36 & build-tools 36.0.0
    // so Gradle never stalls downloading older Android SDK platforms (e.g. API 34).
    afterEvaluate {
        val androidExt = extensions.findByName("android")
        if (androidExt != null) {
            try {
                androidExt.javaClass.getMethod("setCompileSdk", Integer::class.java).invoke(androidExt, 36)
            } catch (_: Exception) {
                try {
                    androidExt.javaClass.getMethod("compileSdkVersion", Int::class.javaPrimitiveType).invoke(androidExt, 36)
                } catch (_: Exception) {}
            }
            try {
                androidExt.javaClass.getMethod("setBuildToolsVersion", String::class.java).invoke(androidExt, "36.0.0")
            } catch (_: Exception) {}
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
