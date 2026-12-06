require 'xcodeproj'
proj = Xcodeproj::Project.open('Hammel.xcodeproj')
target = proj.targets.find { |t| t.name == 'Hammel' } or abort('target Hammel not found')
ref = proj.main_group.new_reference('Icon/hamel.icon')
ref.last_known_file_type = 'folder.iconcomposer.icon'
ref.name = 'hamel.icon'
target.resources_build_phase.add_file_reference(ref, true)
proj.save
puts 'hamel.icon added to the project'
