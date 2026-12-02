module geometry_test @test;
import geometry;

fn void area_and_perimeter()
{
	Rect r = { 3, 4 };
	test::eq(r.area(), 12);
	test::eq(r.perimeter(), 14);
}

fn void squares()
{
	assert(((Rect){ 2, 2 }).is_square());
	assert(!((Rect){ 2, 3 }).is_square());
}
