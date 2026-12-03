module window;
import raylib55::rl;

fn void main()
{
	rl::init_window(480, 160, "c3ro + raylib");
	defer rl::close_window();
	rl::set_target_fps(60);
	while (!rl::window_should_close())
	{
		rl::begin_drawing();
		rl::clear_background(rl::RAYWHITE);
		rl::draw_text("raylib built by a c3ro recipe", 24, 64, 24, rl::DARKGRAY);
		rl::end_drawing();
	}
}
