"""SwiftPM objects and Clang module map needed when probes relink the app."""


def plaude_probe_dependencies(products):
    module_map = products.parent.parent / 'Intermediates.noindex/GeneratedModuleMaps/PlaudeAudioTap.modulemap'
    objects = ('PiKit.o', 'PiriAssistant.o', 'OrbSelection.o', 'PointTakenInk.o', 'PlaudeAudioTap.o')
    return ['-Xcc', f'-fmodule-map-file={module_map}', '-framework', 'AVFAudio',
            *(str(products / name) for name in objects)]
