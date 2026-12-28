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
}
// file_picker 11 은 AGP 9 이면 Kotlin 플러그인을 빼고 AGP 내장 Kotlin 에 맡긴다.
// 그런데 다른 플러그인(file_saver 등)이 아직 Kotlin 플러그인을 직접 써서 Flutter 가
// android.builtInKotlin=false 로 두므로, file_picker 의 Kotlin 코드가 컴파일되지 않는다.
// 그 플러그인들이 내장 Kotlin 으로 옮겨 갈 때까지 file_picker 에만 Kotlin 플러그인을 붙인다.
subprojects {
    if (name == "file_picker") {
        pluginManager.withPlugin("com.android.library") {
            pluginManager.apply("org.jetbrains.kotlin.android")
            extensions.configure<org.jetbrains.kotlin.gradle.dsl.KotlinAndroidProjectExtension> {
                compilerOptions {
                    jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
                }
            }
        }
    }
}

// 윈도우: 프로젝트(D:)와 pub 캐시(C:)의 드라이브가 다르면 Kotlin 증분 컴파일이
// "different roots" 오류로 실패한다. 윈도우에서만 끈다 (맥은 그대로).
if (System.getProperty("os.name").startsWith("Windows")) {
    // Kotlin 플러그인이 작업을 만들며 값을 다시 켜므로, 실행 직전에 끈다.
    gradle.taskGraph.whenReady {
        allTasks.filterIsInstance<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>()
            .forEach { it.incremental = false }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
