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

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
